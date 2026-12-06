@preconcurrency import AVFoundation
import Foundation

/// 格式转换 / 裁剪 / 去静音。输出统一为单声道 16-bit wav。
nonisolated enum AudioTrimmer {
    static func duration(_ url: URL) -> Double {
        guard let f = try? AVAudioFile(forReading: url) else { return 0 }
        return Double(f.length) / f.processingFormat.sampleRate
    }

    /// 读入为单声道 float 采样（任意格式：wav/mp3/m4a/flac/aiff）
    static func readMono(_ url: URL, targetRate: Double? = nil) throws -> (samples: [Float], rate: Double) {
        let file = try AVAudioFile(forReading: url)
        let srcFormat = file.processingFormat
        let rate = targetRate ?? srcFormat.sampleRate
        guard let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: srcFormat, to: outFormat) else {
            throw APIError(message: L("无法读取音频格式"))
        }
        let inCap: AVAudioFrameCount = 32768
        var out: [Float] = []
        out.reserveCapacity(Int(Double(file.length) * rate / srcFormat.sampleRate) + 1024)
        var done = false
        while !done {
            let outBuf = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: AVAudioFrameCount(Double(inCap) * rate / srcFormat.sampleRate) + 1024)!
            var err: NSError?
            let status = converter.convert(to: outBuf, error: &err) { _, outStatus in
                let inBuf = AVAudioPCMBuffer(pcmFormat: srcFormat, frameCapacity: inCap)!
                do { try file.read(into: inBuf, frameCount: inCap) } catch { outStatus.pointee = .endOfStream; return nil }
                if inBuf.frameLength == 0 { outStatus.pointee = .endOfStream; return nil }
                outStatus.pointee = .haveData
                return inBuf
            }
            if let err { throw err }
            if let ch = outBuf.floatChannelData, outBuf.frameLength > 0 {
                out.append(contentsOf: UnsafeBufferPointer(start: ch[0], count: Int(outBuf.frameLength)))
            }
            if status == .endOfStream || status == .error || outBuf.frameLength == 0 { done = true }
        }
        return (out, rate)
    }

    static func writeWav(_ samples: [Float], rate: Double, to url: URL) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
        ]
        try? FileManager.default.removeItem(at: url)
        let f = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let fmt = f.processingFormat
        let chunk = 65536
        var i = 0
        while i < samples.count {
            let n = min(chunk, samples.count - i)
            let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(n))!
            buf.frameLength = AVAudioFrameCount(n)
            samples.withUnsafeBufferPointer { src in
                buf.floatChannelData![0].update(from: src.baseAddress! + i, count: n)
            }
            try f.write(from: buf)
            i += n
        }
    }

    /// 任意格式 → 单声道 wav（可选裁剪区间）
    static func convertToWav(_ src: URL, to dst: URL, range: ClosedRange<Double>? = nil, rate: Double? = nil) throws {
        var (s, r) = try readMono(src, targetRate: rate)
        if let range {
            let a = max(0, Int(range.lowerBound * r)), b = min(s.count, Int(range.upperBound * r))
            if b > a { s = Array(s[a..<b]) }
            fade(&s, rate: r)
        }
        try writeWav(s, rate: r, to: dst)
    }

    /// 去掉首尾超过 keep 秒的静音
    static func trimSilence(_ s: [Float], rate: Double, threshold: Float = 0.01, keep: Double = 0.3) -> [Float] {
        guard let first = s.firstIndex(where: { abs($0) > threshold }),
              let last = s.lastIndex(where: { abs($0) > threshold }) else { return s }
        let k = Int(keep * rate)
        return Array(s[max(0, first - k)...min(s.count - 1, last + k)])
    }

    /// 首尾 10ms 淡入淡出，避免拼接/裁剪处爆音
    static func fade(_ s: inout [Float], rate: Double, ms: Double = 10) {
        let n = min(s.count / 2, Int(rate * ms / 1000))
        guard n > 0 else { return }
        for i in 0..<n {
            let g = Float(i) / Float(n)
            s[i] *= g
            s[s.count - 1 - i] *= g
        }
    }

    /// 波形柱（0…1）
    static func peaks(_ url: URL, bars: Int = 120) -> [Float] {
        guard let (s, _) = try? readMono(url, targetRate: 8000), !s.isEmpty else { return [] }
        return peaks(samples: s, bars: bars)
    }

    static func peaks(samples s: [Float], bars: Int) -> [Float] {
        guard !s.isEmpty, bars > 0 else { return [] }
        let step = max(1, s.count / bars)
        var out: [Float] = []
        var i = 0
        while i < s.count && out.count < bars {
            let slice = s[i..<min(s.count, i + step)]
            var rms: Float = 0
            for v in slice { rms += v * v }
            out.append(sqrt(rms / Float(slice.count)))
            i += step
        }
        let mx = out.max() ?? 1
        return mx > 0 ? out.map { min(1, $0 / mx) } : out
    }
}
