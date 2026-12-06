import Foundation
import Observation

/// 一个用户选择的目录：路径 + bookmark（文件夹被移动/改名后仍能找到）
nonisolated struct StoredDir: Codable, Hashable, Sendable {
    var path: String
    var bookmark: Data?

    init(_ url: URL) {
        path = url.standardizedFileURL.path
        bookmark = try? url.bookmarkData(options: [.withoutImplicitSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
    }
    init(path: String) { self.path = (path as NSString).expandingTildeInPath; bookmark = nil }

    var url: URL { URL(fileURLWithPath: path, isDirectory: true) }

    /// 通过 bookmark 解析当前真实位置；目录不存在时返回 nil（不静默新建）
    mutating func resolve() -> URL? {
        if let bookmark {
            var stale = false
            if let u = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting, .withoutImplicitStartAccessing], relativeTo: nil, bookmarkDataIsStale: &stale),
               FileManager.default.fileExists(atPath: u.path) {
                if stale || u.path != path { self = StoredDir(u) }
                return u
            }
        }
        return FileManager.default.fileExists(atPath: path) ? url : nil
    }
}

nonisolated struct ModelDirEntry: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var dir: StoredDir
}

nonisolated enum SampleTextSource: String, Codable, CaseIterable, Sendable { case builtin, refText }
nonisolated enum EmotionDriveMode: String, Codable, CaseIterable, Sendable { case sampleAudio, vector }
nonisolated enum ExportFormat: String, Codable, CaseIterable, Sendable { case wav, m4a, mp3 }

/// 持久化到 ~/Library/Application Support/IndexVoice/config.json
nonisolated struct AppConfig: Codable, Sendable {
    var setupCompleted = false
    var voicesDir: StoredDir?
    var takesDir: StoredDir?
    var backendDir: StoredDir?
    var qwenDir: StoredDir?
    var hfHome: StoredDir?
    var hfEndpoint: String = ""
    var modelDirs: [ModelDirEntry] = []
    var currentModelID: UUID?

    // 情绪样本
    var sampleTextSource: SampleTextSource = .builtin
    var sampleAlpha: Double = 0.7
    var autoGenerateSamples = true
    // 生成
    var defaultDriveMode: EmotionDriveMode = .sampleAudio
    var autoplay = true
    var defaultLanguage = "auto"
    var exportFormat: ExportFormat = .wav
    // 后端
    var autoStartBackend = true
    var idleUnloadMinutes = 0
    // 未完成任务（退出时写入）
    var pendingSampleJobs: [PendingSampleJob] = []
    var recentVoices: [String] = []
    /// 已复制到角色库的自带角色（可选字段，兼容旧 config）；删除后不再恢复
    var installedBuiltinVoices: [String]?
}

nonisolated struct PendingSampleJob: Codable, Hashable, Sendable {
    var voiceName: String
    var emotion: Emotion
}

enum PathKind: String, CaseIterable, Identifiable {
    case voices, takes, model, backend, qwen, hfHome
    var id: String { rawValue }
    var title: String {
        switch self {
        case .voices: L("角色库目录")
        case .takes: L("输出目录")
        case .model: L("IndexTTS 权重目录")
        case .backend: L("后端代码目录")
        case .qwen: L("Qwen 情绪模型目录")
        case .hfHome: L("HF 缓存目录")
        }
    }
    var hint: String {
        switch self {
        case .voices: L("所有角色文件夹（ref.wav / ref.txt / 头像 / 情绪样本）")
        case .takes: L("生成的音频，按日期分文件夹")
        case .model: L("mlx-indextts2-2.5-fp16 权重，约 2.2GB")
        case .backend: L("mlx-indextts2 仓库 + Python 虚拟环境")
        case .qwen: L("可选：auto-qwen / 文字描述情绪用，留空用后端默认位置")
        case .hfHome: L("w2v-bert、campplus 等依赖小模型（约 2.5GB）")
        }
    }
    var defaultPath: String {
        switch self {
        case .voices: "~/Documents/IndexVoice/Voices"
        case .takes: "~/Documents/IndexVoice/Takes"
        case .model: "~/Models/mlx-indextts2-2.5-fp16"
        case .backend: "~/Library/Application Support/IndexVoice/backend"
        case .qwen: ""
        case .hfHome: "~/.cache/huggingface"
        }
    }
}

@Observable
final class PathsStore {
    static let appSupport: URL = {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("IndexVoice", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()
    static var configURL: URL { appSupport.appendingPathComponent("config.json") }
    static var logsDir: URL {
        let u = appSupport.appendingPathComponent("logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    var config: AppConfig { didSet { save() } }
    /// 启动时解析失败（被删除/移走且 bookmark 也找不到）的目录
    var missing: [PathKind] = []

    init() {
        if let data = try? Data(contentsOf: Self.configURL),
           let c = try? JSONDecoder().decode(AppConfig.self, from: data) {
            config = c
        } else {
            config = AppConfig()
        }
        resolveAll()
    }

    func save() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(config) { try? data.write(to: Self.configURL, options: .atomic) }
    }

    /// 解析所有 bookmark；找不到的记入 missing，由 UI 弹窗让用户重新指定
    func resolveAll() {
        var c = config
        var miss: [PathKind] = []
        func r(_ d: inout StoredDir?, _ k: PathKind) {
            guard var x = d else { return }
            if x.resolve() == nil { miss.append(k) }
            d = x
        }
        r(&c.voicesDir, .voices); r(&c.takesDir, .takes); r(&c.backendDir, .backend)
        r(&c.hfHome, .hfHome); r(&c.qwenDir, .qwen)
        for i in c.modelDirs.indices {
            var d = c.modelDirs[i].dir
            if d.resolve() == nil, c.modelDirs[i].id == c.currentModelID { miss.append(.model) }
            c.modelDirs[i].dir = d
        }
        if c.setupCompleted { missing = miss } else { missing = [] }
        config = c
    }

    // MARK: 便捷访问

    var voicesURL: URL? { config.voicesDir?.url }
    var takesURL: URL? { config.takesDir?.url }
    var backendURL: URL? { config.backendDir?.url }
    var hfHomeURL: URL? { config.hfHome?.url }
    var qwenURL: URL? { config.qwenDir?.url }
    var currentModel: ModelDirEntry? {
        config.modelDirs.first { $0.id == config.currentModelID } ?? config.modelDirs.first
    }
    var modelURL: URL? { currentModel?.dir.url }

    func url(for kind: PathKind) -> URL? {
        switch kind {
        case .voices: voicesURL
        case .takes: takesURL
        case .model: modelURL
        case .backend: backendURL
        case .qwen: qwenURL
        case .hfHome: hfHomeURL
        }
    }

    func set(_ kind: PathKind, _ url: URL?) {
        let d = url.map(StoredDir.init)
        switch kind {
        case .voices: config.voicesDir = d
        case .takes: config.takesDir = d
        case .backend: config.backendDir = d
        case .qwen: config.qwenDir = d
        case .hfHome: config.hfHome = d
        case .model:
            guard let url else { return }
            if let i = config.modelDirs.firstIndex(where: { $0.id == config.currentModelID }) {
                config.modelDirs[i].dir = StoredDir(url)
                config.modelDirs[i].name = url.lastPathComponent
            } else {
                addModelDir(url)
            }
        }
        missing.removeAll { $0 == kind }
    }

    @discardableResult
    func addModelDir(_ url: URL) -> ModelDirEntry {
        let e = ModelDirEntry(name: url.lastPathComponent, dir: StoredDir(url))
        config.modelDirs.append(e)
        config.currentModelID = e.id
        return e
    }

    /// 首次运行时填入默认建议路径（不创建目录；向导里点“完成”时才创建）
    func fillDefaultsIfNeeded() {
        if config.voicesDir == nil { config.voicesDir = StoredDir(path: PathKind.voices.defaultPath) }
        if config.takesDir == nil { config.takesDir = StoredDir(path: PathKind.takes.defaultPath) }
        if config.backendDir == nil { config.backendDir = StoredDir(path: PathKind.backend.defaultPath) }
        if config.hfHome == nil { config.hfHome = StoredDir(path: PathKind.hfHome.defaultPath) }
        if config.modelDirs.isEmpty { addModelDir(URL(fileURLWithPath: (PathKind.model.defaultPath as NSString).expandingTildeInPath)) }
    }

    /// 向导完成：创建用户确认过的目录，并重新生成 bookmark
    func finalizeSetup() {
        let fm = FileManager.default
        for k in [PathKind.voices, .takes, .model, .hfHome] {
            if let u = url(for: k) { try? fm.createDirectory(at: u, withIntermediateDirectories: true) }
        }
        if let b = backendURL { try? fm.createDirectory(at: b.deletingLastPathComponent(), withIntermediateDirectories: true) }
        var c = config
        for k in [\AppConfig.voicesDir, \.takesDir, \.backendDir, \.hfHome, \.qwenDir] {
            if let d = c[keyPath: k], fm.fileExists(atPath: d.path) { c[keyPath: k] = StoredDir(d.url) }
        }
        for i in c.modelDirs.indices where fm.fileExists(atPath: c.modelDirs[i].dir.path) {
            c.modelDirs[i].dir = StoredDir(c.modelDirs[i].dir.url)
        }
        c.setupCompleted = true
        config = c
    }

    static func freeSpace(at url: URL?) -> String {
        guard var u = url else { return "" }
        while !FileManager.default.fileExists(atPath: u.path), u.pathComponents.count > 1 { u = u.deletingLastPathComponent() }
        guard let v = try? u.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
              let cap = v.volumeAvailableCapacityForImportantUsage else { return "" }
        return L("可用 ") + ByteCountFormatter.string(fromByteCount: cap, countStyle: .file)
    }
}
