import Foundation

/// HTTP 客户端。后端的输出路径必须在 `<backendDir>/outputs/` 下，
/// 所以这里生成到 outputs/indexvoice/<uuid>.*，再由调用方移动到用户目录。
nonisolated struct TTSClient: Sendable {
    let baseURL: URL
    let backendDir: URL

    var stagingDir: URL {
        let u = backendDir.appendingPathComponent("outputs/indexvoice", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    /// 返回 (相对 outputs 的路径, 绝对路径)
    func stagingPath(ext: String) -> (String, URL) {
        let name = UUID().uuidString + "." + ext
        return ("outputs/indexvoice/" + name, stagingDir.appendingPathComponent(name))
    }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 900
        c.timeoutIntervalForResource = 3600
        return URLSession(configuration: c)
    }()

    func health() async throws -> HealthResponse {
        var req = URLRequest(url: baseURL.appendingPathComponent("health"))
        req.timeoutInterval = 2
        let (data, _) = try await Self.session.data(for: req)
        return try JSONDecoder().decode(HealthResponse.self, from: data)
    }

    // MARK: IndexVoice 内存管理接口（由 BackendManager 启动脚本注入，见 memoryManagerPy）

    func memory() async throws -> MemoryResponse {
        var req = URLRequest(url: baseURL.appendingPathComponent("indexvoice/memory"))
        req.timeoutInterval = 2
        let (data, _) = try await Self.session.data(for: req)
        return try JSONDecoder().decode(MemoryResponse.self, from: data)
    }

    func setIdleUnload(seconds: Int) async throws {
        let _: [String: Double] = try await post("indexvoice/config", ["idle_unload_s": seconds])
    }

    func unload() async throws -> UnloadResponse {
        try await post("indexvoice/unload", [String: String]())
    }

    private func post<B: Encodable, R: Decodable>(_ path: String, _ body: B) async throws -> R {
        var req = URLRequest(url: baseURL.appendingPathComponent(path))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(body)
        let (data, resp) = try await Self.session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            let detail = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["detail"]
            let msg = detail.map { "\($0)" } ?? String(decoding: data.prefix(400), as: UTF8.self)
            throw APIError(message: String(localized: "后端返回 \(code)：\(msg)"))
        }
        return try JSONDecoder().decode(R.self, from: data)
    }

    /// 生成到暂存区，返回响应 + 暂存文件的绝对路径
    func generate(_ request: GenerateRequest) async throws -> (GenerateResponse, URL) {
        var r = request
        let (rel, abs) = stagingPath(ext: "wav")
        r.outputPath = rel
        let resp: GenerateResponse = try await post("generate", r)
        return (resp, abs)
    }

    func speaker(refAudio: URL, model: String?) async throws -> URL {
        let (rel, abs) = stagingPath(ext: "npz")
        let _: SpeakerResponse = try await post("speaker", SpeakerRequest(refAudio: refAudio.path, outputPath: rel, model: model))
        return abs
    }

    /// 分段流式：每完成一段回调一次（WAV 数据）
    func stream(_ request: GenerateRequest, onSegment: @Sendable (StreamEvent, Data) async -> Void) async throws {
        var req = URLRequest(url: baseURL.appendingPathComponent("generate/stream"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(request)
        let (bytes, _) = try await Self.session.bytes(for: req)
        for try await line in bytes.lines {
            guard let ev = try? JSONDecoder().decode(StreamEvent.self, from: Data(line.utf8)) else { continue }
            if let e = ev.error { throw APIError(message: e) }
            if let b = ev.audioWavBase64, let d = Data(base64Encoded: b) { await onSegment(ev, d) }
        }
    }
}
