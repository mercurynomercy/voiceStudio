import Foundation

nonisolated struct SampleJob: Identifiable, Hashable, Sendable {
    let id = UUID()
    var voiceName: String
    var emotion: Emotion
    var seed: Int?            // nil = 随机新 seed
    var alpha: Double?        // nil = 设置里的「样本情绪强度」
    var overwriteUser = false
}

enum SampleRunner {
    /// 生成单个情绪样本：emotion=<英文名> + emo_alpha + 固定 seed → emotions/<e>.wav + .txt + manifest
    static func run(_ job: SampleJob, ctx: GenContext, scripts: ScriptsStore) async throws {
        guard let voice = ctx.library.voice(named: job.voiceName) else { throw APIError(message: String(localized: "角色不存在：\(job.voiceName)")) }
        if let item = voice.manifest?[job.emotion], item.isUser, !job.overwriteUser { return }

        let ref = try await ctx.ensureSpeakerRef(voice)
        let cfg = ctx.paths.config
        let alpha = job.alpha ?? cfg.sampleAlpha
        let seed = job.seed ?? Int.random(in: 1...99_999)
        var text: String
        if cfg.sampleTextSource == .builtin, let s = scripts.sentence(for: job.emotion, language: voice.meta.language) {
            text = s
        } else {
            text = voice.refText
        }
        if text.isEmpty { text = scripts.sentence(for: job.emotion, language: "zh") ?? "你好。" }

        var params = GenParams()
        params.language = ["zh", "en", "ja", "es", "ar"].contains(voice.meta.language) ? voice.meta.language : "auto"
        var req = ctx.makeRequest(text: text, voice: voice, ref: ref, spec: .preset(job.emotion), alpha: alpha,
                                  driveMode: .vector, params: params, seed: seed)
        req.emotionRefAudio = nil
        req.emotion = job.emotion.rawValue
        let (_, staged) = try await ctx.generateWithCacheRetry(req, voice: voice)

        let fm = FileManager.default
        let dir = EmotionSamples.dir(voice.url)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let dst = EmotionSamples.wavURL(voice.url, job.emotion)
        if fm.fileExists(atPath: dst.path) { try fm.removeItem(at: dst) }
        try fm.moveItem(at: staged, to: dst)
        try text.write(to: EmotionSamples.txtURL(voice.url, job.emotion), atomically: true, encoding: .utf8)
        let refHash = await Task.detached { SpeakerCache.currentHash(of: voice) }.value
        try EmotionSamples.update(voice.url, job.emotion,
                                  item: .init(file: dst.lastPathComponent, text: text, alpha: alpha, seed: seed,
                                              source: "generated", createdAt: iso8601Now()),
                                  refHash: refHash)
        WaveformCache.shared.invalidate(dst)
        ctx.library.reload(voice.name)
    }
}
