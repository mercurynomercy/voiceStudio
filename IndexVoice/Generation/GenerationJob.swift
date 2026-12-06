import Foundation

/// 一次用户合成请求（参数快照：切换角色/参数不影响进行中的任务）
nonisolated struct SynthJob: Identifiable, Sendable {
    let id = UUID()
    var voice: Voice
    var text: String
    var spec: EmotionSpec
    var alpha: Double
    var driveMode: EmotionDriveMode
    var params: GenParams
    var seed: Int
    var source: Source = .studio
    /// 结束回调（长文本项目每段用）
    var outputOverride: URL?

    enum Source: Sendable, Equatable { case studio, project(UUID) }
}

/// 合成执行：分段 → 逐段调用后端 → 拼接 → 写入 Takes + sidecar json
enum SynthRunner {
    struct Progress: Sendable { var done: Int; var total: Int }

    static func run(_ job: SynthJob, ctx: GenContext, onProgress: @escaping (Progress) -> Void) async throws -> Take {
        let start = Date()
        let refPath = try await ctx.ensureSpeakerRef(job.voice)
        let segs = ScriptParser.segments(job.text)
        guard !segs.isEmpty else { throw APIError(message: L("文本为空")) }
        onProgress(.init(done: 0, total: segs.count))

        var pieces: [AudioConcat.Piece] = []
        var staged: [URL] = []
        var lastRTF: Double?
        defer { for u in staged { try? FileManager.default.removeItem(at: u) } }

        for (i, seg) in segs.enumerated() {
            try Task.checkCancellation()
            var spec = job.spec
            if let override = seg.emotion { spec = override.map { .preset($0) } ?? .standard }
            let req = ctx.makeRequest(text: seg.text, voice: job.voice, ref: refPath, spec: spec, alpha: job.alpha,
                                      driveMode: job.driveMode, params: job.params, seed: job.seed &+ i)
            if job.params.streaming {
                let urls = try await ctx.stream(req)
                staged += urls
                for (k, u) in urls.enumerated() {
                    pieces.append(.init(url: u, silenceAfter: k == urls.count - 1 ? seg.pauseAfter : 0))
                }
            } else {
                let (resp, url) = try await ctx.generateWithCacheRetry(req, voice: job.voice)
                staged.append(url)
                lastRTF = resp.rtf
                pieces.append(.init(url: url, silenceAfter: seg.pauseAfter))
            }
            onProgress(.init(done: i + 1, total: segs.count))
        }

        let dst = try job.outputOverride ?? ctx.takes.newTakeURL(voice: job.voice.name)
        try FileManager.default.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
        let duration: Double
        if pieces.count == 1, pieces[0].silenceAfter == 0, let u = pieces[0].url {
            try? FileManager.default.removeItem(at: dst)
            try FileManager.default.moveItem(at: u, to: dst)
            duration = AudioTrimmer.duration(dst)
        } else {
            let p = pieces
            duration = try await Task.detached { try AudioConcat.concat(p, to: dst) }.value
        }
        let elapsed = Date().timeIntervalSince(start)
        let rec = TakeRecord(
            text: job.text, voice: job.voice.name, emotionLabel: job.spec.shortLabel,
            emotion: job.spec.primaryEmotion?.rawValue, spec: job.spec, emoAlpha: job.alpha,
            driveMode: job.driveMode, params: job.params, seed: job.seed, elapsedS: elapsed,
            durationS: duration, rtf: duration > 0 ? elapsed / duration : lastRTF, segments: segs.count,
            createdAt: iso8601Now(), model: ctx.modelPath)
        let take = Take(wavURL: dst, record: rec, date: Date())
        try take.save()
        return take
    }
}

/// 生成上下文：后端客户端 + 路径 + 设置（在主线程构造）
struct GenContext {
    let backend: BackendManager
    let library: VoiceLibrary
    let takes: TakeStore
    let paths: PathsStore

    var modelPath: String? { paths.modelURL?.path }
    var client: TTSClient {
        get throws {
            guard let c = backend.client else { throw APIError(message: L("后端目录未设置")) }
            return c
        }
    }

    /// 返回参考音色路径：优先 speaker_v25.npz（必要时先生成），失败回退 ref.wav
    func ensureSpeakerRef(_ v: Voice) async throws -> String {
        guard v.hasRef else { throw APIError(message: String(localized: "角色「\(v.name)」缺少参考音频 ref.wav")) }
        try await backend.ensureReady()
        let model = modelPath
        let valid = await Task.detached { SpeakerCache.isValid(v, modelPath: model) }.value
        if valid {
            library.cacheStates[v.name] = .ready
            return v.speakerCacheURL.path
        }
        library.cacheStates[v.name] = .building
        do {
            try await SpeakerCache.build(v, client: try client, modelPath: model)
            library.cacheStates[v.name] = .ready
            library.reload(v.name)
            return v.speakerCacheURL.path
        } catch {
            library.cacheStates[v.name] = .failed(error.localizedDescription)
            backend.append(String(localized: "[IndexVoice] 音色缓存失败，回退 ref.wav：\(error.localizedDescription)"))
            return v.refURL.path
        }
    }

    func makeRequest(text: String, voice: Voice, ref: String, spec: EmotionSpec, alpha: Double,
                     driveMode: EmotionDriveMode, params: GenParams, seed: Int) -> GenerateRequest {
        var r = GenerateRequest(text: text, refAudio: ref, outputPath: "")
        r.model = modelPath
        r.language = params.language
        r.emoAlpha = alpha
        r.seed = seed
        r.temperature = params.temperature
        r.diffusionSteps = params.diffusionSteps
        r.cfgRate = params.cfgRate
        r.maxTokens = params.maxTokens
        r.durationFactor = params.durationFactor
        r.textNormalization = params.textNormalization
        if params.targetDurationOn && !params.streaming {
            r.targetDuration = params.targetDuration
            r.fitDuration = true
        }
        if let q = paths.qwenURL { r.qwenEmotionModel = q.path }
        switch spec {
        case .standard: break
        case .preset(let e):
            if driveMode == .sampleAudio, let s = voice.sampleURL(e) {
                r.emotionRefAudio = s.path
            } else {
                r.emotion = e.rawValue      // 样本缺失时自动回退到情绪向量
            }
        case .mix(let m): r.emotion = EmotionSpec.mixString(m)
        case .externalRef(let p): r.emotionRefAudio = p
        case .text(let t): r.useEmoText = true; r.emoText = t
        case .autoQwen: r.emotion = "auto-qwen"
        }
        return r
    }

    /// 生成；若因音色缓存不兼容失败（例如切换了不同 revision 的权重），删除缓存、重建后重试一次
    func generateWithCacheRetry(_ req: GenerateRequest, voice: Voice) async throws -> (GenerateResponse, URL) {
        let c = try client
        do {
            let r = try await c.generate(req)
            backend.recordGeneration(rtf: r.0.rtf, elapsed: r.0.elapsedS)
            return r
        } catch let e as APIError where req.refAudio.hasSuffix(".npz") && (e.message.contains("cache") || e.message.contains("revision") || e.message.contains("speaker")) {
            SpeakerCache.clear(voice)
            library.cacheStates[voice.name] = SpeakerCacheState.none
            var r2 = req
            r2.refAudio = try await ensureSpeakerRef(voice)
            let r = try await c.generate(r2)
            backend.recordGeneration(rtf: r.0.rtf, elapsed: r.0.elapsedS)
            return r
        }
    }

    /// 流式分段生成：每段写成一个暂存 wav
    func stream(_ req: GenerateRequest) async throws -> [URL] {
        let c = try client
        let collector = URLCollector()
        try await c.stream(req) { _, data in
            let (_, abs) = c.stagingPath(ext: "wav")
            try? data.write(to: abs)
            await collector.add(abs)
        }
        return await collector.urls
    }
}

actor URLCollector {
    var urls: [URL] = []
    func add(_ u: URL) { urls.append(u) }
}
