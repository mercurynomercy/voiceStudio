import AppKit
import SwiftUI

struct RootView: View {
    @Environment(AppState.self) private var app

    var body: some View {
        @Bindable var app = app
        HStack(spacing: 0) {
            IconRail()
            Rectangle().fill(Theme.divider).frame(width: 1)
            content
        }
        .background(Theme.mainBG)
        .ignoresSafeArea()
        .overlay(alignment: .topTrailing) {
            if let t = app.toast {
                ToastView(n: t)
                    .padding(.top, 16).padding(.trailing, 16)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .onTapGesture { app.toast = nil }
            }
        }
        .animation(.spring(duration: 0.3), value: app.toast)
        .sheet(isPresented: $app.showSetupWizard) { SetupWizard().environment(app).interactiveDismissDisabled() }
        .sheet(item: $app.importPrefill) { p in ImportWizard(prefill: p).environment(app) }
        .sheet(item: $app.editVoice) { v in EditVoiceSheet(voice: v).environment(app) }
        .sheet(isPresented: Binding(get: { app.batchImportDir != nil }, set: { if !$0 { app.batchImportDir = nil } })) {
            if let d = app.batchImportDir { BatchImportSheet(dir: d).environment(app) }
        }
        .sheet(isPresented: $app.showMissingPaths) { MissingPathsSheet().environment(app) }
        .alert("有未完成的情绪样本任务", isPresented: Binding(get: { !app.pendingResume.isEmpty && !app.showMissingPaths }, set: { if !$0 { app.pendingResume = [] } })) {
            Button("继续生成") { app.resumePending() }
            Button("放弃", role: .cancel) { app.pendingResume = []; app.paths.config.pendingSampleJobs = [] }
        } message: {
            Text("上次退出时还有 \(app.pendingResume.count) 个情绪样本未生成，是否继续？")
        }
        .background(KeyMonitor())
    }

    @ViewBuilder private var content: some View {
        switch app.tab {
        case .studio, .takes:
            StudioLayout()
        case .project:
            LongTextView()
        case .record:
            RecordView()
        case .emotions:
            EmotionLibraryView()
        case .backend:
            BackendView()
        }
    }
}

/// 配音页：角色列表 | 主区 | 右侧面板（+ 最近作品滑出面板）
struct StudioLayout: View {
    @Environment(AppState.self) private var app

    var body: some View {
        HStack(spacing: 0) {
            if app.showSidebar {
                VoiceListView()
                    .frame(width: Theme.sidebarWidth)
                    .transition(.move(edge: .leading).combined(with: .opacity))
                Rectangle().fill(Theme.divider).frame(width: 1)
            }
            StudioView()
                .frame(minWidth: 520, maxWidth: .infinity)
            if app.showInspector {
                Rectangle().fill(Theme.divider).frame(width: 1)
                VoiceSamplePanel()
                    .frame(width: Theme.inspectorWidth)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .overlay(alignment: .trailing) {
            if app.showTakesPanel {
                HStack(spacing: 0) {
                    Rectangle().fill(Theme.divider).frame(width: 1)
                    RecentTakesPanel().frame(width: Theme.takesPanelWidth)
                }
                .background(Theme.panelBG)
                .shadow(color: .black.opacity(0.08), radius: 16, x: -4)
                .transition(.move(edge: .trailing))
            }
        }
        .animation(Theme.animation, value: app.showSidebar)
        .animation(Theme.animation, value: app.showInspector)
        .animation(Theme.animation, value: app.showTakesPanel)
    }
}

/// 焦点不在文本编辑区时：0–8 选语气 Chip，空格播放/暂停结果
struct KeyMonitor: NSViewRepresentable {
    @Environment(AppState.self) private var app

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        context.coordinator.app = app
        context.coordinator.install()
        return v
    }
    func updateNSView(_ nsView: NSView, context: Context) { context.coordinator.app = app }
    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var app: AppState?
        nonisolated(unsafe) var monitor: Any?
        func install() {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
                let mods = e.modifierFlags.intersection([.command, .control, .option])
                let keyCode = e.keyCode
                let chars = e.charactersIgnoringModifiers
                let window = e.window
                let consumed = MainActor.assumeIsolated { () -> Bool in
                    guard let self, let app = self.app, mods.isEmpty else { return false }
                    if let r = window?.firstResponder, r is NSText || r is NSTextView { return false }
                    if window?.attachedSheet != nil || window?.isSheet == true { return false }
                    guard app.tab == .studio else { return false }
                    if keyCode == 49 { // space
                        if let t = app.lastTake { app.player.toggle(t.wavURL); return true }
                        return false
                    }
                    if let c = chars, let d = Int(c), (0...8).contains(d) {
                        app.spec = d == 0 ? .standard : .preset(Emotion.allCases[d - 1])
                        return true
                    }
                    return false
                }
                return consumed ? nil : e
            }
        }
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}

/// 启动时目录找不到：让用户重新指定（不静默新建）
struct MissingPathsSheet: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("找不到以下文件夹", systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.warning)
            Text("这些文件夹可能被移动、改名或所在磁盘未连接。请重新指定位置。").font(Theme.body).foregroundStyle(Theme.text2)
            ForEach(app.paths.missing) { k in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(k.title).font(.system(size: 13, weight: .medium))
                        Text(app.paths.url(for: k)?.path ?? "").font(Theme.mono(11)).foregroundStyle(Theme.text3).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    Button("重新指定…") {
                        if let u = Panels.chooseDirectory(title: String(localized: "重新指定\(k.title)"), start: app.paths.url(for: k)) {
                            app.paths.set(k, u)
                        }
                    }
                }
                .padding(10).card(radius: Theme.rSmall)
            }
            HStack {
                Spacer()
                Button("稍后处理") { dismiss() }
                Button("完成") { app.applyPaths(); app.modelOrBackendChanged(); dismiss() }
                    .buttonStyle(.primary).disabled(!app.paths.missing.isEmpty)
            }
        }
        .padding(24).frame(width: 520)
        .background(Theme.mainBG)
    }
}
