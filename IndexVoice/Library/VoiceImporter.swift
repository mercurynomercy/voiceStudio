import AppKit
import Foundation

/// 创建角色文件夹：ref.wav / ref.txt / avatar.png / meta.json
enum VoiceImporter {
    struct Input {
        var name: String
        var audio: URL
        var trim: ClosedRange<Double>?
        var text: String
        var avatar: NSImage?
        var meta: VoiceMeta
    }

    static func validateName(_ name: String, in root: URL) -> String? {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if n.isEmpty { return L("请输入名字") }
        if n.hasPrefix(".") || n.contains("/") || n.contains(":") { return L("名字不能包含 / : 或以 . 开头") }
        if FileManager.default.fileExists(atPath: root.appendingPathComponent(n).path) { return String(localized: "已存在同名角色「\(n)」") }
        return nil
    }

    static func create(_ input: Input, in root: URL) async throws -> URL {
        let name = input.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let err = validateName(name, in: root) { throw APIError(message: err) }
        let dir = root.appendingPathComponent(name, isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        do {
            let src = input.audio, trim = input.trim, dst = dir.appendingPathComponent("ref.wav")
            try await Task.detached {
                // 保留原采样率（上限 48k），转单声道 16-bit
                let rate = min(48000, (try? AVAudioFileRate(src)) ?? 48000)
                try AudioTrimmer.convertToWav(src, to: dst, range: trim, rate: rate)
            }.value
            try input.text.trimmingCharacters(in: .whitespacesAndNewlines)
                .write(to: dir.appendingPathComponent("ref.txt"), atomically: true, encoding: .utf8)
            if let img = input.avatar { try AvatarWriter.write(img, to: dir) }
            var meta = input.meta
            meta.displayName = name
            meta.createdAt = iso8601Now()
            let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try enc.encode(meta).write(to: dir.appendingPathComponent("meta.json"), options: .atomic)
            return dir
        } catch {
            try? fm.removeItem(at: dir)
            throw error
        }
    }

    /// 替换已有角色的参考音频 / 文本
    static func replaceReference(_ voice: Voice, audio: URL, trim: ClosedRange<Double>?, text: String?) async throws {
        let tmp = voice.url.appendingPathComponent(".ref.new.wav")
        try await Task.detached {
            let rate = min(48000, (try? AVAudioFileRate(audio)) ?? 48000)
            try AudioTrimmer.convertToWav(audio, to: tmp, range: trim, rate: rate)
        }.value
        let fm = FileManager.default
        if fm.fileExists(atPath: voice.refURL.path) { try fm.removeItem(at: voice.refURL) }
        try fm.moveItem(at: tmp, to: voice.refURL)
        if let text { try text.write(to: voice.refTxtURL, atomically: true, encoding: .utf8) }
        SpeakerCache.clear(voice)
        WaveformCache.shared.invalidate(voice.refURL)
    }
}

import AVFoundation
nonisolated func AVAudioFileRate(_ u: URL) throws -> Double {
    try AVAudioFile(forReading: u).processingFormat.sampleRate
}
