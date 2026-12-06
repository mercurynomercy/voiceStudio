import SwiftUI
import UniformTypeIdentifiers

/// .ivproj（JSON）
struct ProjectDoc: Codable {
    struct Segment: Codable, Identifiable, Hashable {
        var id = UUID()
        var voice: String
        var emotion: String?          // nil = 标准
        var text: String
        var audioPath: String?
        var status: Status = .pending
        enum Status: String, Codable { case pending, running, done, failed }
    }
    var name = L("未命名项目")
    var defaultVoice: String?
    var silence = 0.3
    var segments: [Segment] = []
}

struct LongTextView: View {
    @Environment(AppState.self) private var app
    @State private var doc = ProjectDoc()
    @State private var fileURL: URL?
    @State private var selected: UUID?
    @State private var showImport = false
    @State private var importText = ""
    @State private var jobMap: [UUID: UUID] = [:]   // jobID → segmentID
    @State private var errors: [UUID: String] = [:]

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            if doc.segments.isEmpty {
                empty
            } else {
                HStack(spacing: 0) {
                    List(selection: $selected) {
                        ForEach(Array(doc.segments.enumerated()), id: \.element.id) { i, s in
                            row(i, s).tag(s.id)
                        }
                        .onMove { doc.segments.move(fromOffsets: $0, toOffset: $1) }
                    }
                    .listStyle(.inset)
                    .frame(minWidth: 520)
                    Divider()
                    editor.frame(width: 340)
                }
            }
        }
        .background(Theme.mainBG)
        .sheet(isPresented: $showImport) { importSheet }
        .onReceive(NotificationCenter.default.publisher(for: .projectSegmentDone)) { n in handleDone(n) }
    }

    // MARK: 顶部

    private var toolbar: some View {
        HStack(spacing: 8) {
            Text("长文本 / 项目").font(.system(size: 17, weight: .semibold))
            TextField("项目名", text: $doc.name).textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(Theme.text2).frame(width: 160)
            Spacer()
            Button { showImport = true } label: { Label("导入文本", systemImage: "text.badge.plus") }.buttonStyle(.ghost)
            Button { open() } label: { Label("打开", systemImage: "folder") }.buttonStyle(.ghost)
            Button { save() } label: { Label("保存", systemImage: "square.and.arrow.down") }.buttonStyle(.ghost).disabled(doc.segments.isEmpty)
            Divider().frame(height: 20)
            Button("全部生成") { generate(all: true) }.buttonStyle(.ghost).disabled(doc.segments.isEmpty)
            Button("只生成未完成的") { generate(all: false) }.buttonStyle(.ghost).disabled(doc.segments.isEmpty)
            HStack(spacing: 4) {
                Text("段间静音").font(Theme.caption).foregroundStyle(Theme.text2)
                TextField("", value: $doc.silence, format: .number.precision(.fractionLength(1))).textFieldStyle(.roundedBorder).frame(width: 44)
                Text("秒").font(Theme.caption).foregroundStyle(Theme.text2)
            }
            Button { mergeExport() } label: { Label("合并导出", systemImage: "square.and.arrow.up") }
                .buttonStyle(.primary).disabled(!doc.segments.contains { $0.status == .done })
        }
        .padding(.horizontal, 24).frame(height: 56)
    }

    private var empty: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "film").font(.system(size: 34)).foregroundStyle(Theme.text3)
            Text("导入长文本后会按句子自动切分（每段 ≤150 字）").foregroundStyle(Theme.text2)
            Text("可以用 [角色名|情绪] 台词 的写法批量指定角色和情绪").font(Theme.caption).foregroundStyle(Theme.text3)
            HStack {
                Button("导入文本") { showImport = true }.buttonStyle(.primary)
                Button("打开项目…") { open() }.buttonStyle(.ghost)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: 行

    private func row(_ i: Int, _ s: ProjectDoc.Segment) -> some View {
        HStack(spacing: 10) {
            Text("\(i + 1)").font(Theme.mono(11)).foregroundStyle(Theme.text3).frame(width: 26, alignment: .trailing)
            Menu {
                ForEach(app.library.sortedVoices) { v in Button(v.displayName) { update(s.id) { $0.voice = v.name; $0.status = .pending } } }
            } label: { AvatarView(voice: app.library.voice(named: s.voice), size: 26) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help(s.voice)
            Menu {
                Button("标准") { update(s.id) { $0.emotion = nil; $0.status = .pending } }
                ForEach(Emotion.allCases) { e in Button(e.name) { update(s.id) { $0.emotion = e.rawValue; $0.status = .pending } } }
            } label: {
                let e = s.emotion.flatMap(Emotion.init(rawValue:))
                EmotionTag(label: e?.name ?? L("标准"), emotion: e)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            Text(s.text).font(.system(size: 13)).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
            status(s)
            if let p = s.audioPath, s.status == .done {
                let u = URL(fileURLWithPath: p)
                Button { app.player.toggle(u) } label: { Image(systemName: app.player.isPlaying(u) ? "stop.fill" : "play.fill") }.buttonStyle(.plain).foregroundStyle(Theme.accent)
            }
            Button { generate(ids: [s.id]) } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.plain).foregroundStyle(Theme.text2)
                .help("重新生成").disabled(s.status == .running)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private func status(_ s: ProjectDoc.Segment) -> some View {
        switch s.status {
        case .pending: Text("待生成").font(Theme.caption).foregroundStyle(Theme.text3)
        case .running: ProgressView().controlSize(.small)
        case .done: Text("完成").font(Theme.caption).foregroundStyle(Theme.success)
        case .failed: Text("失败").font(Theme.caption).foregroundStyle(Theme.error).help(errors[s.id] ?? "")
        }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let id = selected, let i = doc.segments.firstIndex(where: { $0.id == id }) {
                Text("第 \(i + 1) 段").font(.system(size: 13, weight: .semibold))
                TextEditor(text: Binding(get: { doc.segments[i].text }, set: { doc.segments[i].text = $0; doc.segments[i].status = .pending }))
                    .font(.system(size: 15)).scrollContentBackground(.hidden).padding(8)
                    .background(RoundedRectangle(cornerRadius: Theme.rMedium).fill(Theme.fieldBG))
                HStack {
                    Button("删除此段") { doc.segments.remove(at: i); selected = nil }.buttonStyle(.ghost)
                    Spacer()
                    Button("生成此段") { generate(ids: [id]) }.buttonStyle(.primary)
                }
            } else {
                Text("选择左侧一段进行编辑").foregroundStyle(Theme.text3).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(16)
        .background(Theme.panelBG)
    }

    private var importSheet: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("导入长文本").font(.system(size: 16, weight: .semibold))
            Text("中文按 。！？… 切分，英文按 .!? 切分，每段 ≤150 字。每行可用「[角色名|情绪] 台词」指定角色和情绪；没有前缀的行使用当前角色。")
                .font(Theme.caption).foregroundStyle(Theme.text2)
            TextEditor(text: $importText).font(.system(size: 13)).frame(height: 300).border(Theme.cardBorder)
            HStack {
                Button("从文件…") {
                    if let u = Panels.chooseFile(types: ["txt", "md", "srt"], title: L("选择文本")), var s = try? String(contentsOf: u, encoding: .utf8) {
                        if u.pathExtension == "srt" { s = ScriptParser.stripSRT(s) }
                        importText = s
                    }
                }
                Spacer()
                Button("取消") { showImport = false }
                Button("导入") {
                    let def = app.selectedVoiceName ?? app.library.sortedVoices.first?.name ?? ""
                    doc.defaultVoice = def
                    doc.segments += ScriptParser.projectLines(importText).map { l in
                        let v = l.voice.flatMap { n in app.library.voices.first { $0.name == n || $0.displayName == n }?.name } ?? def
                        let e: String? = l.emotion.flatMap { $0?.rawValue }
                        return ProjectDoc.Segment(voice: v, emotion: e, text: l.text)
                    }
                    importText = ""; showImport = false
                }.buttonStyle(.primary)
            }
        }
        .padding(20).frame(width: 620)
    }

    // MARK: 生成

    private func update(_ id: UUID, _ f: (inout ProjectDoc.Segment) -> Void) {
        if let i = doc.segments.firstIndex(where: { $0.id == id }) { f(&doc.segments[i]) }
    }

    private var projectDir: URL? {
        app.paths.takesURL?.appendingPathComponent("_projects", isDirectory: true)
            .appendingPathComponent(doc.name.replacingOccurrences(of: "/", with: "_"), isDirectory: true)
    }

    private func generate(all: Bool) {
        generate(ids: doc.segments.filter { all || $0.status != .done }.map(\.id))
    }

    private func generate(ids: [UUID]) {
        guard let dir = projectDir else { return }
        for id in ids {
            guard let s = doc.segments.first(where: { $0.id == id }), let v = app.library.voice(named: s.voice) else {
                update(id) { $0.status = .failed }; errors[id] = L("角色不存在"); continue
            }
            let e = s.emotion.flatMap(Emotion.init(rawValue:))
            var p = v.meta.params ?? GenParams()
            p.seed = Int.random(in: 1...99_999)
            let idx = (doc.segments.firstIndex { $0.id == id } ?? 0) + 1
            var job = SynthJob(voice: v, text: s.text, spec: e.map { .preset($0) } ?? .standard, alpha: v.meta.defaultEmotion?.alpha ?? 0.6,
                               driveMode: app.paths.config.defaultDriveMode, params: p, seed: p.seed)
            job.source = .project(id)
            job.outputOverride = dir.appendingPathComponent(String(format: "%03d_%@.wav", idx, id.uuidString.prefix(6) as CVarArg))
            jobMap[job.id] = id
            update(id) { $0.status = .running }
            app.jobs.enqueue(job)
        }
    }

    private func handleDone(_ n: Notification) {
        guard let jobID = n.userInfo?["job"] as? UUID, let segID = jobMap.removeValue(forKey: jobID),
              let result = n.userInfo?["result"] as? Result<Take, Error> else { return }
        switch result {
        case .success(let t): update(segID) { $0.status = .done; $0.audioPath = t.wavURL.path }
        case .failure(let e): update(segID) { $0.status = .failed }; errors[segID] = e.localizedDescription
        }
        if let fileURL { try? write(to: fileURL) }
    }

    private func mergeExport() {
        let pieces = doc.segments.compactMap { s -> AudioConcat.Piece? in
            guard s.status == .done, let p = s.audioPath else { return nil }
            return AudioConcat.Piece(url: URL(fileURLWithPath: p), silenceAfter: doc.silence)
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = doc.name + ".wav"
        panel.allowedContentTypes = [.wav]
        guard panel.runModal() == .OK, let dst = panel.url else { return }
        Task {
            do {
                let d = try await Task.detached { try AudioConcat.concat(pieces, to: dst) }.value
                app.notify(.success, L("合并导出完成"), String(format: L("%d 段 · %.1f 秒"), pieces.count, d))
            } catch { app.notify(.error, L("合并失败"), error.localizedDescription) }
        }
    }

    // MARK: 文件

    private func save() {
        if let fileURL { try? write(to: fileURL); app.notify(.success, L("已保存项目")); return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = doc.name + ".ivproj"
        panel.allowedContentTypes = [UTType(filenameExtension: "ivproj") ?? .json]
        guard panel.runModal() == .OK, let u = panel.url else { return }
        do { try write(to: u); fileURL = u; app.notify(.success, L("已保存项目"), u.lastPathComponent) } catch { app.notify(.error, L("保存失败"), error.localizedDescription) }
    }

    private func write(to u: URL) throws {
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var d = doc
        for i in d.segments.indices where d.segments[i].status == .running { d.segments[i].status = .pending }
        try enc.encode(d).write(to: u, options: .atomic)
    }

    private func open() {
        guard let u = Panels.chooseFile(types: ["ivproj", "json"], title: L("打开项目")),
              let d = try? Data(contentsOf: u), let p = try? JSONDecoder().decode(ProjectDoc.self, from: d) else { return }
        doc = p; fileURL = u; selected = nil
    }
}
