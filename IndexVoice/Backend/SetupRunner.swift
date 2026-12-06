import Foundation
import Observation

/// 运行 Bundle 里的 setup.sh（或单独下载权重），实时输出日志与进度
@Observable
final class SetupRunner {
    private(set) var running = false
    private(set) var progress: Double = 0
    private(set) var stage = ""
    private(set) var log: [String] = []
    private(set) var exitCode: Int32?
    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var partial = ""
    @ObservationIgnored private var modelDirToWatch: URL?
    @ObservationIgnored private var watchTask: Task<Void, Never>?

    var succeeded: Bool { exitCode == 0 }

    static var scriptURL: URL? { Bundle.main.url(forResource: "setup", withExtension: "sh") }

    func runSetup(paths: PathsStore, downloadModel: Bool) {
        guard let script = Self.scriptURL else { log.append(L("找不到 setup.sh")); exitCode = 1; return }
        var env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        env["PATH"] = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        env["BACKEND_DIR"] = paths.backendURL?.path ?? ""
        env["MODEL_DIR"] = paths.modelURL?.path ?? ""
        if let h = paths.hfHomeURL { env["HF_HOME"] = h.path }
        let ep = paths.config.hfEndpoint.trimmingCharacters(in: .whitespaces)
        if !ep.isEmpty { env["HF_ENDPOINT"] = ep }
        env["DOWNLOAD_MODEL"] = downloadModel ? "1" : "0"
        env["PYTHONUNBUFFERED"] = "1"
        modelDirToWatch = downloadModel ? paths.modelURL : nil
        launch(URL(fileURLWithPath: "/bin/bash"), [script.path], env: env)
    }

    /// 只下载权重（设置页 / 向导里「下载到此文件夹」）
    func downloadModel(paths: PathsStore) {
        guard let dir = paths.modelURL, let backend = paths.backendURL else { return }
        var env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        env["PATH"] = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        if let h = paths.hfHomeURL { env["HF_HOME"] = h.path }
        let ep = paths.config.hfEndpoint.trimmingCharacters(in: .whitespaces)
        if !ep.isEmpty { env["HF_ENDPOINT"] = ep }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        modelDirToWatch = dir
        let args = ["download", ModelDirValidator.hfRepo, "--local-dir", dir.path]
        if let hf = BackendManager.findHF() {
            launch(hf, args, env: env)
        } else if let uv = BackendManager.findUV(), FileManager.default.fileExists(atPath: backend.appendingPathComponent("pyproject.toml").path) {
            launch(uv, ["run", "--project", backend.path, "hf"] + args, env: env)
        } else {
            log.append(L("找不到 hf 命令。请先完成后端安装，或运行：pip install -U \"huggingface_hub[hf_xet]\""))
            exitCode = 1
        }
    }

    func cancel() { process?.terminate() }

    private func launch(_ exe: URL, _ args: [String], env: [String: String]) {
        guard !running else { return }
        running = true; exitCode = nil; progress = 0; log = []; stage = L("准备中")
        let p = Process()
        p.executableURL = exe; p.arguments = args; p.environment = env
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            guard !d.isEmpty else { h.readabilityHandler = nil; return }
            let s = String(decoding: d, as: UTF8.self)
            Task { @MainActor in self?.consume(s) }
        }
        p.terminationHandler = { [weak self] proc in
            let code = proc.terminationStatus
            Task { @MainActor in self?.finish(code) }
        }
        do { try p.run(); process = p; startWatchingDownload() } catch {
            log.append(String(localized: "启动失败：\(error.localizedDescription)")); running = false; exitCode = 1
        }
    }

    /// hf download 的进度条是 tty 控制序列，难以解析 → 直接统计目录大小估算进度（约 2.18GB）
    private func startWatchingDownload() {
        watchTask?.cancel()
        guard let dir = modelDirToWatch else { return }
        let base = progress
        watchTask = Task { [weak self] in
            while !Task.isCancelled {
                let size = await Task.detached { Self.dirSize(dir) }.value
                guard let self else { return }
                let frac = min(1, Double(size) / 2_180_000_000)
                if frac > 0.001 {
                    self.stage = L("下载权重 ") + ByteCountFormatter.string(fromByteCount: size, countStyle: .file) + " / 2.2 GB"
                    self.progress = max(self.progress, max(base, 72) / 100 + frac * (1 - max(base, 72) / 100))
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    nonisolated static func dirSize(_ dir: URL) -> Int64 {
        guard let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var t: Int64 = 0
        for case let u as URL in e { t += Int64((try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        return t
    }

    private func consume(_ s: String) {
        let combined = partial + s.replacingOccurrences(of: "\r", with: "\n")
        var lines = combined.components(separatedBy: "\n")
        partial = lines.removeLast()
        for l in lines where !l.trimmingCharacters(in: .whitespaces).isEmpty {
            if l.hasPrefix("##PROGRESS ") {
                let parts = l.dropFirst(11).split(separator: " ", maxSplits: 1)
                if let v = Double(parts.first ?? "") { progress = max(progress, v / 100) }
                if parts.count > 1 { stage = String(parts[1]) }
            } else {
                log.append(l)
                if log.count > 3000 { log.removeFirst(log.count - 3000) }
            }
        }
    }

    private func finish(_ code: Int32) {
        watchTask?.cancel()
        running = false
        exitCode = code
        process = nil
        if code == 0 { progress = 1; stage = L("完成") } else { stage = String(localized: "失败（退出代码 \(code)）") }
    }
}
