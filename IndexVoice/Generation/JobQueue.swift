import Foundation
import Observation

/// 后端同一时间只跑一个任务。优先级：用户合成 > 音色缓存 > 情绪样本。
/// 情绪样本以「单个情绪」为粒度排队，用户点合成时会在当前情绪完成后插队。
@Observable
final class JobQueue {
    // 用户合成
    private(set) var synthQueue: [SynthJob] = []
    private(set) var currentSynth: SynthJob?
    private(set) var synthProgress = SynthRunner.Progress(done: 0, total: 0)
    // 情绪样本
    private(set) var sampleQueue: [SampleJob] = [] { didSet { onQueueChanged?() } }
    private(set) var currentSample: SampleJob? { didSet { onQueueChanged?() } }
    /// 每个角色本轮样本任务的总数（用于「3/8」）
    private(set) var sampleBatchTotal: [String: Int] = [:]
    // 音色缓存预热
    private(set) var cacheQueue: [String] = []

    var paused = false
    private(set) var running = false

    @ObservationIgnored private var loopTask: Task<Void, Never>?
    @ObservationIgnored private var synthTask: Task<Take, Error>?
    @ObservationIgnored var makeContext: (() -> GenContext)?
    @ObservationIgnored var scripts: ScriptsStore?
    @ObservationIgnored var onSynthDone: ((SynthJob, Result<Take, Error>) -> Void)?
    @ObservationIgnored var onSampleError: ((SampleJob, Error) -> Void)?
    @ObservationIgnored var onSamplesFinished: ((String) -> Void)?
    /// 队列变化时回调（用于随时持久化未完成任务，崩溃也不丢）
    @ObservationIgnored var onQueueChanged: (() -> Void)?

    var isSynthesizing: Bool { currentSynth != nil || !synthQueue.isEmpty }

    // MARK: 入队

    func enqueue(_ job: SynthJob) {
        synthQueue.append(job)
        kick()
    }

    func enqueueSamples(voice: String, emotions: [Emotion] = Emotion.allCases, seed: Int? = nil, alpha: Double? = nil, overwriteUser: Bool = false) {
        var added = 0
        for e in emotions where !isPending(voice: voice, emotion: e) {
            sampleQueue.append(SampleJob(voiceName: voice, emotion: e, seed: seed, alpha: alpha, overwriteUser: overwriteUser))
            added += 1
        }
        if added > 0 { sampleBatchTotal[voice, default: 0] += added }
        kick()
    }

    func warmCache(_ voice: String) {
        guard !cacheQueue.contains(voice) else { return }
        cacheQueue.append(voice)
        kick()
    }

    func cancelSynth() {
        synthQueue.removeAll()
        synthTask?.cancel()
    }

    func cancelSamples(voice: String? = nil) {
        sampleQueue.removeAll { voice == nil || $0.voiceName == voice }
        if let voice { sampleBatchTotal[voice] = nil } else { sampleBatchTotal = [:] }
    }

    // MARK: 状态查询（UI）

    func isPending(voice: String, emotion: Emotion) -> Bool {
        (currentSample?.voiceName == voice && currentSample?.emotion == emotion)
            || sampleQueue.contains { $0.voiceName == voice && $0.emotion == emotion }
    }

    func isRunning(voice: String, emotion: Emotion) -> Bool {
        currentSample?.voiceName == voice && currentSample?.emotion == emotion
    }

    /// (已完成, 总数)；没有任务时 nil
    func sampleProgress(voice: String) -> (Int, Int)? {
        guard let total = sampleBatchTotal[voice], total > 0 else { return nil }
        let remaining = sampleQueue.filter { $0.voiceName == voice }.count + (currentSample?.voiceName == voice ? 1 : 0)
        return (total - remaining, total)
    }

    var pendingForPersist: [PendingSampleJob] {
        (currentSample.map { [$0] } ?? []) .plus(sampleQueue).map { PendingSampleJob(voiceName: $0.voiceName, emotion: $0.emotion) }
    }

    // MARK: 执行循环

    private func kick() {
        guard loopTask == nil else { return }
        loopTask = Task { [weak self] in
            await self?.loop()
            self?.loopTask = nil
        }
    }

    private func loop() async {
        running = true
        defer { running = false }
        while true {
            guard let ctxMaker = makeContext else { return }
            if !synthQueue.isEmpty {
                let job = synthQueue.removeFirst()
                currentSynth = job
                synthProgress = .init(done: 0, total: max(1, ScriptParser.segments(job.text).count))
                let ctx = ctxMaker()
                let t = Task { () throws -> Take in
                    try await SynthRunner.run(job, ctx: ctx) { p in self.synthProgress = p }
                }
                synthTask = t
                let result: Result<Take, Error>
                do { result = .success(try await t.value) } catch { result = .failure(error) }
                synthTask = nil
                currentSynth = nil
                onSynthDone?(job, result)
                continue
            }
            if !cacheQueue.isEmpty {
                let name = cacheQueue.removeFirst()
                let ctx = ctxMaker()
                if let v = ctx.library.voice(named: name), v.hasRef {
                    _ = try? await ctx.ensureSpeakerRef(v)
                }
                continue
            }
            if !sampleQueue.isEmpty && !paused, let scripts {
                let job = sampleQueue.removeFirst()
                currentSample = job
                do {
                    try await SampleRunner.run(job, ctx: ctxMaker(), scripts: scripts)
                } catch {
                    onSampleError?(job, error)
                }
                currentSample = nil
                if !sampleQueue.contains(where: { $0.voiceName == job.voiceName }) {
                    sampleBatchTotal[job.voiceName] = nil
                    onSamplesFinished?(job.voiceName)
                }
                continue
            }
            return
        }
    }
}

private extension Array {
    func plus(_ other: [Element]) -> [Element] { self + other }
}
