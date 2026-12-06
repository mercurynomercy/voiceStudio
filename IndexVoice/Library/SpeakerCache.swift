import CryptoKit
import Foundation

/// 音色缓存 `.cache/speaker_v25.npz` + `.cache/ref.hash`
/// ref.hash 第一行 = "sha256:<ref.wav 哈希>"，第二行 = 生成缓存时使用的权重目录
nonisolated enum SpeakerCache {
    nonisolated static func sha256(of url: URL) -> String? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        var hasher = SHA256()
        while let chunk = try? h.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return "sha256:" + hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// 带简单内存缓存（按修改时间+大小），避免每次扫描都重算
    nonisolated(unsafe) private static var memo: [String: (Date, Int, String)] = [:]
    private static let lock = NSLock()

    nonisolated static func currentHash(of v: Voice) -> String? {
        let u = v.refURL
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: u.path),
              let mod = attrs[.modificationDate] as? Date, let size = attrs[.size] as? Int else { return nil }
        lock.lock()
        if let m = memo[u.path], m.0 == mod, m.1 == size { lock.unlock(); return m.2 }
        lock.unlock()
        guard let h = sha256(of: u) else { return nil }
        lock.lock(); memo[u.path] = (mod, size, h); lock.unlock()
        return h
    }

    nonisolated static func storedInfo(_ v: Voice) -> (hash: String, model: String)? {
        guard let s = try? String(contentsOf: v.cacheDir.appendingPathComponent("ref.hash"), encoding: .utf8) else { return nil }
        let lines = s.components(separatedBy: "\n")
        return (lines.first ?? "", lines.count > 1 ? lines[1] : "")
    }

    /// 缓存是否有效（ref.wav 未变 + 同一权重目录）
    nonisolated static func isValid(_ v: Voice, modelPath: String?) -> Bool {
        guard FileManager.default.fileExists(atPath: v.speakerCacheURL.path),
              let info = storedInfo(v), let cur = currentHash(of: v) else { return false }
        return info.hash == cur && (modelPath == nil || info.model.isEmpty || info.model == modelPath)
    }

    /// 生成缓存：调 /speaker，把暂存区的 npz 移到角色 .cache/
    static func build(_ v: Voice, client: TTSClient, modelPath: String?) async throws {
        let staged = try await client.speaker(refAudio: v.refURL, model: modelPath)
        let fm = FileManager.default
        try fm.createDirectory(at: v.cacheDir, withIntermediateDirectories: true)
        if fm.fileExists(atPath: v.speakerCacheURL.path) { try fm.removeItem(at: v.speakerCacheURL) }
        try fm.moveItem(at: staged, to: v.speakerCacheURL)
        let h = currentHash(of: v) ?? ""
        try (h + "\n" + (modelPath ?? "")).write(to: v.cacheDir.appendingPathComponent("ref.hash"), atomically: true, encoding: .utf8)
    }

    static func clear(_ v: Voice) {
        try? FileManager.default.removeItem(at: v.speakerCacheURL)
        try? FileManager.default.removeItem(at: v.cacheDir.appendingPathComponent("ref.hash"))
    }
}
