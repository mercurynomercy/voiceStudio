import Foundation

/// emotions/manifest.json
nonisolated struct EmotionManifest: Codable, Hashable, Sendable {
    struct Item: Codable, Hashable, Sendable {
        var file: String
        var text: String
        var alpha: Double
        var seed: Int
        var source: String        // "generated" | "user"
        var createdAt: String
        var isUser: Bool { source == "user" }
    }
    var sourceRefHash: String = ""
    var items: [String: Item] = [:]

    subscript(e: Emotion) -> Item? {
        get { items[e.rawValue] }
        set { items[e.rawValue] = newValue }
    }
}

nonisolated enum EmotionSamples {
    static func dir(_ voice: URL) -> URL { voice.appendingPathComponent("emotions", isDirectory: true) }
    static func manifestURL(_ voice: URL) -> URL { dir(voice).appendingPathComponent("manifest.json") }
    static func wavURL(_ voice: URL, _ e: Emotion) -> URL { dir(voice).appendingPathComponent("\(e.rawValue).wav") }
    static func txtURL(_ voice: URL, _ e: Emotion) -> URL { dir(voice).appendingPathComponent("\(e.rawValue).txt") }

    nonisolated static func load(_ voice: URL) -> EmotionManifest? {
        guard let d = try? Data(contentsOf: manifestURL(voice)) else { return nil }
        return try? JSONDecoder().decode(EmotionManifest.self, from: d)
    }

    static func save(_ m: EmotionManifest, _ voice: URL) throws {
        try FileManager.default.createDirectory(at: dir(voice), withIntermediateDirectories: true)
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try enc.encode(m).write(to: manifestURL(voice), options: .atomic)
    }

    /// 更新单条（读-改-写，避免覆盖其它条目）
    static func update(_ voice: URL, _ e: Emotion, item: EmotionManifest.Item?, refHash: String? = nil) throws {
        var m = load(voice) ?? EmotionManifest()
        m[e] = item
        if let refHash { m.sourceRefHash = refHash }
        try save(m, voice)
    }

    /// 用用户自己的录音/文件替换某条样本（标记为 user）
    static func replaceWithUserFile(_ voice: URL, _ e: Emotion, file: URL, text: String) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: dir(voice), withIntermediateDirectories: true)
        let dst = wavURL(voice, e)
        let tmp = dir(voice).appendingPathComponent(".\(e.rawValue).tmp.wav")
        try? fm.removeItem(at: tmp)
        try AudioTrimmer.convertToWav(file, to: tmp)
        if fm.fileExists(atPath: dst.path) { try fm.removeItem(at: dst) }
        try fm.moveItem(at: tmp, to: dst)
        try text.write(to: txtURL(voice, e), atomically: true, encoding: .utf8)
        try update(voice, e, item: .init(file: dst.lastPathComponent, text: text, alpha: 0, seed: 0, source: "user", createdAt: iso8601Now()))
    }
}
