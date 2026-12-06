import SwiftUI
import UniformTypeIdentifiers

struct StudioView: View {
    @Environment(AppState.self) private var app
    @State private var globalSearch = false

    var body: some View {
        @Bindable var app = app
        VStack(spacing: 0) {
            // 顶部栏 56pt
            HStack(spacing: 8) {
                if !app.showSidebar {
                    IconButton(icon: "sidebar.left", help: L("展开角色列表  ⌘\\")) { app.showSidebar = true }
                }
                Text("声音克隆").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.text)
                Spacer()
                IconButton(icon: "magnifyingglass", active: globalSearch, help: L("搜索角色 / 历史")) { globalSearch.toggle() }
                    .popover(isPresented: $globalSearch, arrowEdge: .bottom) { GlobalSearchPopover(isPresented: $globalSearch) }
                IconButton(icon: "clock.arrow.circlepath", active: app.showTakesPanel, help: L("最近作品  ⌘Y")) {
                    app.showTakesPanel.toggle()
                }
            }
            .padding(.leading, app.showSidebar ? 24 : 20).padding(.trailing, 16)
            .frame(height: 56)

            if app.library.voices.isEmpty && app.library.rootURL != nil {
                EmptyLibraryCard()
            } else {
                VoicePickerBar().padding(.horizontal, 24).padding(.bottom, 8)
                ScriptSection().padding(.horizontal, 24)
                VStack(spacing: 10) {
                    if app.showResultBar, let t = app.lastTake {
                        ResultBar(take: t).transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    Composer()
                }
                .padding(.horizontal, 24).padding(.bottom, 20).padding(.top, 8)
                .animation(.spring(duration: 0.3), value: app.showResultBar)
            }
        }
        .background(Theme.mainBG)
    }
}

/// 没有任何角色时的引导卡片
struct EmptyLibraryCard: View {
    @Environment(AppState.self) private var app
    var body: some View {
        VStack {
            Spacer()
            VStack(alignment: .leading, spacing: 18) {
                Image(systemName: "person.wave.2.fill").font(.system(size: 30)).foregroundStyle(Theme.accent)
                Text("导入第一个角色").font(.system(size: 20, weight: .semibold))
                Text("只需要三样东西，App 会自动生成 8 种情绪样本。").foregroundStyle(Theme.text2)
                VStack(alignment: .leading, spacing: 10) {
                    step(1, L("准备日常语气的 ref.wav"), L("5–15 秒，单人、无背景音乐、平时说话的语气"))
                    step(2, L("对应的 ref.txt"), L("参考音频里说的话，逐字一致"))
                    step(3, L("头像"), L("PNG / JPG / WebP，可跳过"))
                }
                HStack {
                    Button { app.importPrefill = ImportPrefill() } label: { Label("导入角色", systemImage: "plus") }
                        .buttonStyle(.primary)
                    Button { app.tab = .record } label: { Label("去录音", systemImage: "mic") }
                        .buttonStyle(.ghost)
                }
            }
            .padding(28).frame(width: 460).card(radius: Theme.rLarge, composer: true)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private func step(_ n: Int, _ t: String, _ d: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(n)").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.accent)
                .frame(width: 22, height: 22).background(Circle().fill(Theme.accentLight))
            VStack(alignment: .leading, spacing: 2) {
                Text(t).font(.system(size: 13, weight: .medium))
                Text(d).font(Theme.caption).foregroundStyle(Theme.text2)
            }
        }
    }
}

/// 剧本标题行 + 编辑区 + 字数
struct ScriptSection: View {
    @Environment(AppState.self) private var app

    var body: some View {
        @Bindable var app = app
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: "line.3.horizontal").foregroundStyle(Theme.text2)
                Text("剧本").font(.system(size: 14, weight: .semibold))
                Spacer()
                Button { importScript() } label: { Label("导入剧本", systemImage: "doc.badge.plus") }.buttonStyle(.ghost)
                Menu {
                    Button("粘贴") { paste(clean: false) }
                    Button("粘贴并清理") { paste(clean: true) }
                } label: { Label("粘贴", systemImage: "doc.on.clipboard") }
                    .menuStyle(.borderlessButton).fixedSize().font(.system(size: 12)).foregroundStyle(Theme.text2)
                    .padding(.horizontal, 6)
                Menu {
                    Button("停顿 0.5 秒") { insert(UILanguage.effectiveIsEnglish ? "[pause 0.5s]" : "[停顿 0.5s]") }
                    Button("停顿 1 秒") { insert(UILanguage.effectiveIsEnglish ? "[pause 1s]" : "[停顿 1s]") }
                    Divider()
                    Button("发音标注（选中文字后）") { NotificationCenter.default.post(name: .insertIntoEditor, object: nil, userInfo: ["annotate": true]) }
                    Divider()
                    Menu("情绪段落") {
                        Button("标准（恢复）") { insert(UILanguage.effectiveIsEnglish ? "[emotion:standard]" : "[情绪:标准]") }
                        ForEach(Emotion.allCases) { e in Button(e.name) { insert(UILanguage.effectiveIsEnglish ? "[emotion:\(e.rawValue)]" : "[情绪:\(e.zh)]") } }
                    }
                } label: { Label("插入", systemImage: "plus") }
                    .menuStyle(.borderlessButton).fixedSize().font(.system(size: 12)).foregroundStyle(Theme.text2)
                    .padding(.horizontal, 6)
                    .help("发音标注语法：<银行|YIN2 HANG2>（拼音）、<minute|M IH1 . N AH0 T>（CMU）、<今日|きょう>（假名）")
            }
            ScriptEditor(text: $app.scriptText)
                .frame(maxHeight: .infinity)
            HStack {
                let n = ScriptParser.charCount(app.scriptText)
                if n > ScriptParser.suggestedLength {
                    Label("将自动分段生成", systemImage: "scissors").font(Theme.caption).foregroundStyle(Theme.warning)
                }
                Spacer()
                Text("\(n) 字").font(Theme.mono(11))
                    .foregroundStyle(n > ScriptParser.suggestedLength ? Theme.warning : Theme.text3)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .importScript)) { _ in importScript() }
    }

    private func insert(_ s: String) { NotificationCenter.default.post(name: .insertIntoEditor, object: nil, userInfo: ["text": s]) }

    private func paste(clean: Bool) {
        guard let s = NSPasteboard.general.string(forType: .string) else { return }
        insert(clean ? ScriptParser.clean(s) : s)
    }

    private func importScript() {
        guard let u = Panels.chooseFile(types: ["txt", "md", "srt"], title: L("导入剧本（.txt / .md / .srt）")),
              var s = try? String(contentsOf: u, encoding: .utf8) else { return }
        switch u.pathExtension.lowercased() {
        case "srt": s = ScriptParser.stripSRT(s)
        case "md": s = ScriptParser.stripMarkdown(s)
        default: break
        }
        NotificationCenter.default.post(name: .insertIntoEditor, object: nil, userInfo: ["replaceAll": s])
        app.scriptText = s
    }
}

/// 全局搜索：角色 + 历史作品
struct GlobalSearchPopover: View {
    @Environment(AppState.self) private var app
    @Binding var isPresented: Bool
    @State private var q = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SearchField(text: $q, placeholder: L("搜索角色或历史文本"))
            let ql = q.lowercased()
            let voices = q.isEmpty ? [] : app.library.voices.filter { $0.displayName.lowercased().contains(ql) || $0.meta.tags.contains { $0.lowercased().contains(ql) } }
            let takes = q.isEmpty ? [] : app.takes.takes.filter { $0.record.text.lowercased().contains(ql) }.prefix(20)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if !voices.isEmpty { Text("角色").font(Theme.caption).foregroundStyle(Theme.text3) }
                    ForEach(voices) { v in
                        HStack { AvatarView(voice: v, size: 22); Text(v.displayName); Spacer() }
                            .padding(6).contentShape(Rectangle())
                            .onTapGesture { app.selectedVoiceName = v.name; isPresented = false }
                    }
                    if !takes.isEmpty { Text("历史作品").font(Theme.caption).foregroundStyle(Theme.text3).padding(.top, 6) }
                    ForEach(Array(takes)) { t in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t.record.text.prefix(40)).lineLimit(1)
                            Text("\(t.record.voice) · \(t.dayKey)").font(Theme.caption).foregroundStyle(Theme.text3)
                        }
                        .padding(6).contentShape(Rectangle())
                        .onTapGesture { app.loadTake(t); isPresented = false }
                    }
                }
            }
            .frame(height: 280)
        }
        .padding(12).frame(width: 340)
    }
}
