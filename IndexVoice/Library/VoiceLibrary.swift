import AppKit
import CoreServices
import Foundation
import Observation

/// 扫描角色库目录，FSEvents 监听变化，自动增删改
@Observable
final class VoiceLibrary {
    private(set) var voices: [Voice] = []
    var cacheStates: [String: SpeakerCacheState] = [:]
    private(set) var rootURL: URL?
    @ObservationIgnored private var watcher: FSWatcher?
    @ObservationIgnored private var rescanTask: Task<Void, Never>?

    /// 已保存：收藏置顶，其余按名字
    var sortedVoices: [Voice] {
        voices.sorted {
            if $0.meta.favorite != $1.meta.favorite { return $0.meta.favorite }
            return $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
        }
    }

    func voice(named n: String?) -> Voice? {
        guard let n else { return nil }
        return voices.first { $0.name == n }
    }

    func setRoot(_ url: URL?) {
        rootURL = url
        watcher = nil
        voices = []
        guard let url else { return }
        rescan()
        watcher = FSWatcher(path: url.path) { [weak self] in
            Task { @MainActor in self?.scheduleRescan() }
        }
    }

    private func scheduleRescan() {
        rescanTask?.cancel()
        rescanTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.rescan()
        }
    }

    func rescan() {
        guard let root = rootURL else { return }
        Task {
            let loaded = await Task.detached { () -> [Voice] in
                let items = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
                return items.compactMap(Voice.load(from:))
            }.value
            if loaded != self.voices { self.voices = loaded }
            for v in loaded where self.cacheStates[v.name] == nil || self.cacheStates[v.name] == SpeakerCacheState.none {
                if v.cacheExists, let h = v.refHash, h == SpeakerCache.currentHash(of: v) { self.cacheStates[v.name] = .ready }
            }
        }
    }

    func reload(_ name: String) {
        guard let root = rootURL else { return }
        if let v = Voice.load(from: root.appendingPathComponent(name)) {
            if let i = voices.firstIndex(where: { $0.name == name }) { voices[i] = v } else { voices.append(v) }
        } else {
            voices.removeAll { $0.name == name }
        }
    }

    func update(_ v: Voice) throws {
        try v.saveMeta()
        if let i = voices.firstIndex(where: { $0.name == v.name }) { voices[i] = v }
    }

    func toggleFavorite(_ v: Voice) {
        var x = v; x.meta.favorite.toggle()
        try? update(x)
    }

    /// 移到废纸篓
    func trash(_ v: Voice) throws {
        try FileManager.default.trashItem(at: v.url, resultingItemURL: nil)
        voices.removeAll { $0.name == v.name }
    }

    /// 改名：同步重命名文件夹
    func rename(_ v: Voice, to newName: String) throws -> Voice {
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/", with: "／")
        guard !clean.isEmpty else { throw APIError(message: L("名字不能为空")) }
        guard clean != v.name else { return v }
        let dst = v.url.deletingLastPathComponent().appendingPathComponent(clean)
        guard !FileManager.default.fileExists(atPath: dst.path) else { throw APIError(message: String(localized: "已存在同名角色「\(clean)」")) }
        try FileManager.default.moveItem(at: v.url, to: dst)
        guard var nv = Voice.load(from: dst) else { throw APIError(message: L("重命名失败")) }
        nv.meta.displayName = clean
        try nv.saveMeta()
        voices.removeAll { $0.name == v.name }
        voices.append(nv)
        cacheStates[clean] = cacheStates.removeValue(forKey: v.name)
        return nv
    }

    /// 修改角色库目录时：把现有角色移动到新位置
    static func moveAll(from old: URL, to new: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: new, withIntermediateDirectories: true)
        for item in try fm.contentsOfDirectory(at: old, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            let dst = new.appendingPathComponent(item.lastPathComponent)
            if !fm.fileExists(atPath: dst.path) { try fm.moveItem(at: item, to: dst) }
        }
    }
}

/// FSEvents 封装（递归监听目录树）
nonisolated final class FSWatcher: @unchecked Sendable {
    private nonisolated(unsafe) var stream: FSEventStreamRef?
    private let callback: () -> Void

    init(path: String, callback: @escaping () -> Void) {
        self.callback = callback
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let cb: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            Unmanaged<FSWatcher>.fromOpaque(info).takeUnretainedValue().callback()
        }
        stream = FSEventStreamCreate(nil, cb, &ctx, [path] as CFArray,
                                     FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3,
                                     UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer))
        if let stream {
            FSEventStreamSetDispatchQueue(stream, .main)
            FSEventStreamStart(stream)
        }
    }

    deinit {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }
}
