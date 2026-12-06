@preconcurrency import AVFoundation
import CoreAudio
import Foundation
import Observation

struct InputDevice: Identifiable, Hashable {
    let id: AudioDeviceID
    let name: String
}

/// 麦克风录音：AVAudioEngine 输入 tap → 内存 → 停止时写 48kHz 16-bit 单声道 wav（去首尾静音）
@Observable
final class Recorder {
    enum State: Equatable { case idle, countdown(Int), recording, finished }
    private(set) var state: State = .idle
    private(set) var levelDB: Float = -80
    private(set) var peakDB: Float = -80
    private(set) var clipped = false
    private(set) var elapsed: Double = 0
    private(set) var livePeaks: [Float] = []
    private(set) var devices: [InputDevice] = []
    var selectedDevice: AudioDeviceID?
    private(set) var permissionDenied = false
    /// 启动录音失败的原因（显示在录音页）
    private(set) var errorMessage: String?

    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private let buffer = SampleBuffer()
    @ObservationIgnored private var rate: Double = 48000
    @ObservationIgnored private var countdownTask: Task<Void, Never>?
    @ObservationIgnored private var meterTask: Task<Void, Never>?

    init() { refreshDevices() }

    func refreshDevices() {
        devices = Self.inputDevices()
        if selectedDevice == nil { selectedDevice = Self.defaultInputDevice() }
    }

    func requestPermission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined:
            let ok = await AVCaptureDevice.requestAccess(for: .audio)
            permissionDenied = !ok
            return ok
        default:
            permissionDenied = true
            return false
        }
    }

    /// 倒数 3 秒后开始录音
    func startWithCountdown() {
        countdownTask?.cancel()
        countdownTask = Task {
            guard await requestPermission() else { return }
            for i in stride(from: 3, through: 1, by: -1) {
                state = .countdown(i)
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { state = .idle; return }
            }
            do { try start() } catch {
                stopEngine()
                errorMessage = String(localized: "无法开始录音：\(error.localizedDescription)")
                state = .idle
            }
        }
    }

    private func start() throws {
        buffer.reset()
        errorMessage = nil
        livePeaks = []; clipped = false; elapsed = 0; peakDB = -80
        let e = AVAudioEngine()
        let input = e.inputNode
        if let dev = selectedDevice, dev != Self.defaultInputDevice(), let unit = input.audioUnit {
            var id = dev
            AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id, UInt32(MemoryLayout<AudioDeviceID>.size))
        }
        // 用硬件输入格式；采样率 / 声道为 0 说明设备不可用，直接报错而不是让 installTap 抛 ObjC 异常
        let fmt = input.inputFormat(forBus: 0)
        guard fmt.sampleRate > 0, fmt.channelCount > 0 else {
            throw NSError(domain: "IndexVoice", code: 1, userInfo: [NSLocalizedDescriptionKey: L("没有可用的麦克风输入")])
        }
        rate = fmt.sampleRate
        input.installTap(onBus: 0, bufferSize: 2048, format: fmt, block: Self.makeTap(buffer))
        try e.start()
        engine = e
        state = .recording
        meterTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let (rms, peak, count) = self.buffer.recentStats(window: Int(self.rate * 0.05))
                self.levelDB = rms > 0 ? 20 * log10(rms) : -80
                let p = peak > 0 ? 20 * log10(peak) : -80
                self.peakDB = max(self.peakDB - 0.5, p)
                if peak >= 0.99 { self.clipped = true }
                self.elapsed = Double(count) / self.rate
                self.livePeaks.append(min(1, rms * 4))
                if self.livePeaks.count > 300 { self.livePeaks.removeFirst() }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    func cancel() {
        countdownTask?.cancel()
        stopEngine()
        state = .idle
    }

    /// 停止并写入 wav，返回文件路径
    func stop(to url: URL) throws -> URL {
        stopEngine()
        let raw = buffer.snapshot()
        var s = raw
        // 重采样到 48k
        if abs(rate - 48000) > 1 {
            let tmp = url.deletingLastPathComponent().appendingPathComponent(".rec_raw.wav")
            try AudioTrimmer.writeWav(s, rate: rate, to: tmp)
            s = try AudioTrimmer.readMono(tmp, targetRate: 48000).samples
            try? FileManager.default.removeItem(at: tmp)
        }
        s = AudioTrimmer.trimSilence(s, rate: 48000, threshold: 0.015, keep: 0.3)
        try AudioTrimmer.writeWav(s, rate: 48000, to: url)
        state = .finished
        return url
    }

    private func stopEngine() {
        meterTask?.cancel()
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }

    /// 音频线程回调必须是 nonisolated：在 MainActor 方法里直接写闭包会被推断为 @MainActor，
    /// Swift 6 会在音频线程上做隔离检查并崩溃（dispatch_assert_queue）。
    nonisolated private static func makeTap(_ buf: SampleBuffer) -> AVAudioNodeTapBlock {
        { pcm, _ in
            guard let ch = pcm.floatChannelData else { return }
            buf.append(UnsafeBufferPointer(start: ch[0], count: Int(pcm.frameLength)))
        }
    }

    // MARK: CoreAudio 设备列表

    static func defaultInputDevice() -> AudioDeviceID? {
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        return AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id) == noErr ? id : nil
    }

    static func inputDevices() -> [InputDevice] {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration, mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
            var sz: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &sz) == noErr, sz > 0 else { return nil }
            let bl = UnsafeMutableRawPointer.allocate(byteCount: Int(sz), alignment: 16)
            defer { bl.deallocate() }
            guard AudioObjectGetPropertyData(id, &a, 0, nil, &sz, bl) == noErr else { return nil }
            let list = UnsafeMutableAudioBufferListPointer(bl.assumingMemoryBound(to: AudioBufferList.self))
            guard list.reduce(0, { $0 + Int($1.mNumberChannels) }) > 0 else { return nil }
            var nameAddr = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var name: Unmanaged<CFString>?
            var nsz = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            guard AudioObjectGetPropertyData(id, &nameAddr, 0, nil, &nsz, &name) == noErr, let n = name?.takeRetainedValue() else { return nil }
            return InputDevice(id: id, name: n as String)
        }
    }
}

/// 线程安全的采样缓冲（音频线程写，主线程读）
nonisolated final class SampleBuffer: @unchecked Sendable {
    private var data: [Float] = []
    private let lock = NSLock()
    func reset() { lock.lock(); data.removeAll(keepingCapacity: true); lock.unlock() }
    func append(_ p: UnsafeBufferPointer<Float>) { lock.lock(); data.append(contentsOf: p); lock.unlock() }
    func snapshot() -> [Float] { lock.lock(); defer { lock.unlock() }; return data }
    func recentStats(window: Int) -> (Float, Float, Int) {
        lock.lock(); defer { lock.unlock() }
        let n = data.count
        guard n > 0 else { return (0, 0, 0) }
        let s = data[max(0, n - window)..<n]
        var sum: Float = 0, peak: Float = 0
        for v in s { sum += v * v; peak = max(peak, abs(v)) }
        return (sqrt(sum / Float(s.count)), peak, n)
    }
}
