import AppKit
import Observation
import SwiftUI

enum NavTab: Int, CaseIterable, Identifiable {
    case studio = 1, project, record, emotions, takes, backend
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .studio: L("配音")
        case .project: L("长文本 / 项目")
        case .record: L("录制新声音")
        case .emotions: L("情绪库")
        case .takes: L("输出文件夹")
        case .backend: L("工具 / 后端")
        }
    }
    var icon: String {
        switch self {
        case .studio: "waveform.badge.mic"
        case .project: "film"
        case .record: "mic"
        case .emotions: "heart.text.square"
        case .takes: "folder"
        case .backend: "wrench.and.screwdriver"
        }
    }
}

struct AppNotification: Identifiable, Hashable {
    enum Kind { case success, info, warning, error }
    let id = UUID()
    var kind: Kind
    var title: String
    var detail: String = ""
    var date = Date()
}

/// 导入向导预填
struct ImportPrefill: Identifiable {
    let id = UUID()
    var audio: URL?
    var text: String = ""
    var avatar: URL?
    var name: String = ""
    var startStep = 0
    var replaceVoice: String?
}

@Observable
final class AppState {
    let paths: PathsStore
    let backend: BackendManager
    let library = VoiceLibrary()
    let takes = TakeStore()
    let jobs = JobQueue()
    let player = AudioPlayer()
    let scripts = ScriptsStore()
    let setup = SetupRunner()

    // 导航与布局
    var tab: NavTab = .studio
    var showSidebar = true
    var showInspector = true
    var showTakesPanel = false
    var showSetupWizard = false
    var showMissingPaths = false
    var importPrefill: ImportPrefill?
    var batchImportDir: URL?
    var editVoice: Voice?
    var showVoiceSwitcher = false
    var focusSearch = false
    var pendingResume: [PendingSampleJob] = []

    // 选中角色
    var selectedVoiceName: String? {
        didSet {
            guard let n = selectedVoiceName, n != oldValue else { return }
            loadVoiceDefaults(n)
            touchRecent(n)
            if let v = library.voice(named: n), v.hasRef, library.cacheStates[n] != .ready { jobs.warmCache(n) }
        }
    }
    var selectedVoice: Voice? { library.voice(named: selectedVoiceName) }

    // 配音编辑区
    var scriptText = ""
    var spec: EmotionSpec = .standard
    var emoAlpha = 0.6
    var driveMode: EmotionDriveMode = .sampleAudio
    var params = GenParams()
    var lastTake: Take?
    var showResultBar = false

    // 通知 / toast
    var notifications: [AppNotification] = []
    var unreadCount = 0
    var toast: AppNotification?
    @ObservationIgnored private var toastTask: Task<Void, Never>?

    init() {
        paths = PathsStore()
        backend = BackendManager(paths: paths)
        driveMode = paths.config.defaultDriveMode
        params.language = paths.config.defaultLanguage

        jobs.scripts = scripts
        jobs.makeContext = { [unowned self] in
            GenContext(backend: backend, library: library, takes: takes, paths: paths)
        }
        jobs.onSynthDone = { [weak self] job, result in self?.synthFinished(job, result) }
        jobs.onSampleError = { [weak self] job, err in
            self?.notify(.error, L("情绪样本生成失败"), "\(job.voiceName) · \(job.emotion.name)：\(err.localizedDescription)", toast: false)
        }
        jobs.onSamplesFinished = { [weak self] voice in
            self?.notify(.success, L("情绪样本已生成"), String(localized: "「\(voice)」的情绪样本已完成"), toast: false)
        }
        backend.onError = { [weak self] msg in self?.notify(.error, L("后端错误"), msg) }
        jobs.onQueueChanged = { [weak self] in
            guard let self else { return }
            let p = self.jobs.pendingForPersist
            if p != self.paths.config.pendingSampleJobs { self.paths.config.pendingSampleJobs = p }
        }

        if !paths.config.setupCompleted {
            paths.fillDefaultsIfNeeded()
            showSetupWizard = true
        } else {
            applyPaths()
            if !paths.missing.isEmpty { showMissingPaths = true }
            if paths.config.autoStartBackend { backend.start() }
            pendingResume = paths.config.pendingSampleJobs
        }
    }

    /// 路径变化后刷新各个 store
    func applyPaths() {
        library.setRoot(paths.voicesURL)
        installBuiltinVoices()
        takes.setRoot(paths.takesURL)
        backend.refreshInstalledState()
        if selectedVoiceName == nil {
            Task {
                try? await Task.sleep(for: .milliseconds(600))
                if self.selectedVoiceName == nil {
                    self.selectedVoiceName = self.paths.config.recentVoices.first(where: { self.library.voice(named: $0) != nil })
                        ?? self.library.sortedVoices.first?.name
                }
            }
        }
    }

    /// 首次遇到的自带角色复制到角色库（后台线程：~/Documents 可能触发隐私授权而阻塞）
    func installBuiltinVoices() {
        guard paths.config.setupCompleted, let root = paths.voicesURL else { return }
        let already = Set(paths.config.installedBuiltinVoices ?? [])
        guard !Set(BuiltinVoices.names).isSubset(of: already) else { return }
        Task {
            let done = await Task.detached { BuiltinVoices.install(into: root, alreadyInstalled: already) }.value
            guard !done.isEmpty else { return }
            self.paths.config.installedBuiltinVoices = Array(already.union(done)).sorted()
            self.library.rescan()
        }
    }

    /// 权重或后端目录改变 → 自动重启后端
    func modelOrBackendChanged() {
        Task {
            if backend.status != .notInstalled && backend.status != .stopped || backend.isInstalled {
                await backend.restart()
            }
        }
    }

    // MARK: 最近使用

    func touchRecent(_ name: String) {
        var r = paths.config.recentVoices.filter { $0 != name }
        r.insert(name, at: 0)
        paths.config.recentVoices = Array(r.prefix(20))
    }

    var recentVoices: [Voice] { paths.config.recentVoices.compactMap { library.voice(named: $0) } }

    // MARK: 按角色记忆参数

    func loadVoiceDefaults(_ name: String) {
        guard let v = library.voice(named: name) else { return }
        params = v.meta.params ?? { var p = GenParams(); p.language = paths.config.defaultLanguage; return p }()
        if let d = v.meta.defaultEmotion {
            spec = d.spec
            emoAlpha = d.alpha
        } else {
            spec = .standard
            emoAlpha = 0.6
        }
    }

    func persistParams() {
        guard var v = selectedVoice else { return }
        if v.meta.params != params {
            v.meta.params = params
            try? library.update(v)
        }
    }

    func setDefaultEmotion() {
        guard var v = selectedVoice else { return }
        v.meta.defaultEmotion = DefaultEmotion(spec: spec, alpha: emoAlpha)
        try? library.update(v)
        notify(.success, L("已设为默认情绪"), "\(v.name)：\(spec.shortLabel)")
    }

    // MARK: 合成

    var canSynthesize: Bool { selectedVoice?.hasRef == true && !scriptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && backend.status != .notInstalled }

    var synthDisabledReason: String? {
        if backend.status == .notInstalled { return L("后端未安装，请在「工具 / 后端」页安装") }
        if case .error(let m) = backend.status { return String(localized: "后端错误：\(m)") }
        guard let v = selectedVoice else { return L("请先选择角色") }
        if !v.hasRef { return L("该角色缺少参考音频") }
        if scriptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return L("请输入要配音的文字") }
        return nil
    }

    func synthesize(newSeed: Bool = false) {
        guard canSynthesize, let v = selectedVoice else { return }
        if newSeed || !params.seedLocked { params.seed = Int.random(in: 1...99_999) }
        persistParams()
        touchRecent(v.name)
        jobs.enqueue(SynthJob(voice: v, text: scriptText, spec: spec, alpha: emoAlpha, driveMode: driveMode, params: params, seed: params.seed))
    }

    /// 同参数换 seed 重新生成
    func regenerate(_ t: Take) {
        guard let v = library.voice(named: t.record.voice) else { return }
        var p = t.record.params
        p.seed = Int.random(in: 1...99_999)
        jobs.enqueue(SynthJob(voice: v, text: t.record.text, spec: t.record.spec, alpha: t.record.emoAlpha,
                              driveMode: t.record.driveMode, params: p, seed: p.seed))
    }

    private func synthFinished(_ job: SynthJob, _ result: Result<Take, Error>) {
        guard job.source == .studio else {
            NotificationCenter.default.post(name: .projectSegmentDone, object: nil, userInfo: ["job": job.id, "result": result])
            return
        }
        switch result {
        case .success(let t):
            takes.add(t)
            lastTake = t
            withAnimation(Theme.animation) { showResultBar = true }
            if paths.config.autoplay { player.play(t.wavURL) }
            notify(.success, L("合成完成"), String(format: L("%@ · %.1f 秒音频，用时 %.1f 秒"), t.record.voice, t.record.durationS, t.record.elapsedS), toast: false)
        case .failure(let e):
            if e is CancellationError { notify(.info, L("已取消合成"), ""); return }
            notify(.error, L("合成失败"), e.localizedDescription)
        }
    }

    /// 载入作品参数（文本、角色、参数全部填回编辑区）
    func loadTake(_ t: Take) {
        if library.voice(named: t.record.voice) != nil { selectedVoiceName = t.record.voice }
        scriptText = t.record.text
        spec = t.record.spec
        emoAlpha = t.record.emoAlpha
        driveMode = t.record.driveMode
        params = t.record.params
        params.seed = t.record.seed
        tab = .studio
        showTakesPanel = false
    }

    // MARK: 导出

    func export(_ t: Take) {
        let panel = NSSavePanel()
        let fmt = paths.config.exportFormat
        panel.nameFieldStringValue = t.wavURL.deletingPathExtension().lastPathComponent + "." + fmt.rawValue
        panel.allowedContentTypes = [.init(filenameExtension: fmt.rawValue)!]
        let accessory = ExportFormatAccessory(format: fmt) { f in
            panel.nameFieldStringValue = (panel.nameFieldStringValue as NSString).deletingPathExtension + "." + f.rawValue
            panel.allowedContentTypes = [.init(filenameExtension: f.rawValue)!]
        }
        panel.accessoryView = accessory.view
        guard panel.runModal() == .OK, let dst = panel.url else { return }
        let format = ExportFormat(rawValue: dst.pathExtension.lowercased()) ?? .wav
        Task {
            do {
                try await Task.detached { try TakeStore.export(t.wavURL, to: dst, format: format) }.value
                notify(.success, L("已导出"), dst.lastPathComponent)
            } catch { notify(.error, L("导出失败"), error.localizedDescription) }
        }
    }

    func exportMany(_ ts: [Take]) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        panel.prompt = L("导出到此文件夹")
        guard panel.runModal() == .OK, let dir = panel.url else { return }
        let fmt = paths.config.exportFormat
        Task {
            var n = 0
            for t in ts {
                let dst = dir.appendingPathComponent(t.wavURL.deletingPathExtension().lastPathComponent + "." + fmt.rawValue)
                if (try? await Task.detached { try TakeStore.export(t.wavURL, to: dst, format: fmt) }.value) != nil { n += 1 }
            }
            notify(.success, L("批量导出完成"), String(localized: "\(n) 个文件"))
        }
    }

    // MARK: 情绪样本

    func generateSamples(for v: Voice, emotions: [Emotion] = Emotion.allCases, onlyGenerated: Bool = true) {
        let list = emotions.filter { e in !onlyGenerated || v.manifest?[e]?.isUser != true }
        jobs.enqueueSamples(voice: v.name, emotions: list)
    }

    func persistPendingJobs() {
        paths.config.pendingSampleJobs = jobs.pendingForPersist
    }

    func resumePending() {
        let grouped = Dictionary(grouping: pendingResume, by: \.voiceName)
        for (voice, items) in grouped { jobs.enqueueSamples(voice: voice, emotions: items.map(\.emotion)) }
        pendingResume = []
        paths.config.pendingSampleJobs = []
    }

    // MARK: 通知

    func notify(_ kind: AppNotification.Kind, _ title: String, _ detail: String = "", toast: Bool = true) {
        let n = AppNotification(kind: kind, title: title, detail: detail)
        notifications.insert(n, at: 0)
        if notifications.count > 100 { notifications.removeLast() }
        unreadCount += 1
        if toast || kind == .error {
            self.toast = n
            toastTask?.cancel()
            toastTask = Task {
                try? await Task.sleep(for: .seconds(kind == .error ? 6 : 3))
                if !Task.isCancelled { withAnimation { self.toast = nil } }
            }
        }
    }

    // MARK: Finder

    func reveal(_ url: URL?) {
        guard let url else { return }
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    func openFolder(_ url: URL?) {
        guard let url else { return }
        NSWorkspace.shared.open(url)
    }
}

extension Notification.Name {
    static let projectSegmentDone = Notification.Name("IndexVoice.projectSegmentDone")
    static let insertIntoEditor = Notification.Name("IndexVoice.insertIntoEditor")
}

/// NSSavePanel 的格式选择
final class ExportFormatAccessory: NSObject {
    let view: NSView
    private let onChange: (ExportFormat) -> Void
    private let popup: NSPopUpButton

    init(format: ExportFormat, onChange: @escaping (ExportFormat) -> Void) {
        self.onChange = onChange
        popup = NSPopUpButton(frame: .zero, pullsDown: false)
        var formats: [ExportFormat] = [.wav, .m4a]
        if TakeStore.ffmpegURL != nil { formats.append(.mp3) }
        popup.addItems(withTitles: formats.map { $0.rawValue.uppercased() })
        popup.selectItem(withTitle: format.rawValue.uppercased())
        let label = NSTextField(labelWithString: L("格式："))
        let stack = NSStackView(views: [label, popup])
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        view = stack
        super.init()
        popup.target = self
        popup.action = #selector(changed)
    }

    @objc private func changed() {
        if let t = popup.titleOfSelectedItem, let f = ExportFormat(rawValue: t.lowercased()) { onChange(f) }
    }
}
