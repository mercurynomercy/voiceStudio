import AppKit
import Foundation

nonisolated enum SpeakerCacheState: Equatable, Sendable {
    case none, building, ready, failed(String)
}

/// 一个角色 = 角色库里的一个文件夹（文件夹名 = 角色名）
nonisolated struct Voice: Identifiable, Hashable {
    var id: String { name }
    var name: String
    var url: URL
    var meta: VoiceMeta
    var hasRef: Bool
    var refText: String
    var avatarURL: URL?
    var manifest: EmotionManifest?
    var refHash: String?          // .cache/ref.hash 里记录的（缓存建立时的）哈希
    var cacheExists: Bool
    var avatarModDate: Date?

    var refURL: URL { url.appendingPathComponent("ref.wav") }
    var refTxtURL: URL { url.appendingPathComponent("ref.txt") }
    var metaURL: URL { url.appendingPathComponent("meta.json") }
    var cacheDir: URL { url.appendingPathComponent(".cache", isDirectory: true) }
    var speakerCacheURL: URL { cacheDir.appendingPathComponent("speaker_v25.npz") }
    var displayName: String { meta.displayName.isEmpty ? name : meta.displayName }

    func sampleURL(_ e: Emotion) -> URL? {
        guard manifest?[e] != nil else { return nil }
        let u = EmotionSamples.wavURL(url, e)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }
    var sampleCount: Int { Emotion.allCases.filter { sampleURL($0) != nil }.count }
    var hasAnySamples: Bool { sampleCount > 0 }

    /// 名字首字（中文）或前两个字母（英文）
    var initials: String { Self.initials(displayName) }
    static func initials(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard let f = t.first else { return "?" }
        if f.isLetter && f.isASCII {
            let words = t.split(separator: " ")
            if words.count >= 2 { return String(words[0].prefix(1) + words[1].prefix(1)).uppercased() }
            return String(t.prefix(2)).uppercased()
        }
        return String(f)
    }

    /// 从磁盘读取一个角色文件夹（后台线程安全）
    nonisolated static func load(from dir: URL) -> Voice? {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else { return nil }
        let name = dir.lastPathComponent
        guard !name.hasPrefix(".") else { return nil }
        let metaURL = dir.appendingPathComponent("meta.json")
        var meta = (try? Data(contentsOf: metaURL)).flatMap { try? JSONDecoder().decode(VoiceMeta.self, from: $0) } ?? VoiceMeta(displayName: name)
        if meta.displayName.isEmpty { meta.displayName = name }
        let refText = (try? String(contentsOf: dir.appendingPathComponent("ref.txt"), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var avatar: URL?
        for ext in ["png", "jpg", "jpeg", "webp"] {
            let u = dir.appendingPathComponent("avatar.\(ext)")
            if fm.fileExists(atPath: u.path) { avatar = u; break }
        }
        let cache = dir.appendingPathComponent(".cache")
        let hash = (try? String(contentsOf: cache.appendingPathComponent("ref.hash"), encoding: .utf8))?
            .components(separatedBy: "\n").first
        return Voice(
            name: name, url: dir, meta: meta,
            hasRef: fm.fileExists(atPath: dir.appendingPathComponent("ref.wav").path),
            refText: refText, avatarURL: avatar,
            manifest: EmotionSamples.load(dir),
            refHash: hash,
            cacheExists: fm.fileExists(atPath: cache.appendingPathComponent("speaker_v25.npz").path),
            avatarModDate: avatar.flatMap { (try? fm.attributesOfItem(atPath: $0.path))?[.modificationDate] as? Date }
        )
    }

    func saveMeta() throws {
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try enc.encode(meta).write(to: metaURL, options: .atomic)
    }
}
