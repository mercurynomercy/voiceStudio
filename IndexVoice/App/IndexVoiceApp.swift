import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    var state: AppState?

    private var signalSources: [DispatchSourceSignal] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .aqua)   // 固定浅色
        // SIGTERM / SIGINT（例如 kill、注销）也走正常退出流程，确保后端被关闭
        for sig in [SIGTERM, SIGINT] {
            signal(sig, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            src.setEventHandler { NSApp.terminate(nil) }
            src.resume()
            signalSources.append(src)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        // 未完成的情绪样本任务记入 config，下次启动询问是否继续
        state?.persistPendingJobs()
        state?.persistParams()
        // SIGTERM → 3 秒 → SIGKILL，确保没有残留 Python 进程
        state?.backend.stopSync()
    }
}

@main
struct IndexVoiceApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var state: AppState

    init() {
        // 必须在任何本地化查找之前设定界面语言
        UILanguage.applyAtLaunch()
        _state = State(initialValue: AppState())
    }

    var body: some Scene {
        WindowGroup("IndexVoice") {
            RootView()
                .environment(state)
                .preferredColorScheme(.light)
                .frame(minWidth: 1200, minHeight: 760)
                .onAppear {
                    delegate.state = state
                    #if DEBUG
                    DebugHooks.install(state)
                    #endif
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1440, height: 900)
        .commands { AppCommands(state: state) }

        Settings {
            SettingsView()
                .environment(state)
                .preferredColorScheme(.light)
        }
    }
}

struct AppCommands: Commands {
    let state: AppState

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("导入角色…") { state.importPrefill = ImportPrefill() }
                .keyboardShortcut("i", modifiers: .command)
            Button("导入剧本…") { NotificationCenter.default.post(name: .importScript, object: nil) }
        }
        CommandGroup(after: .saveItem) {
            Button("导出当前结果…") { if let t = state.lastTake { state.export(t) } }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(state.lastTake == nil)
        }
        CommandMenu("配音") {
            Button("合成音频") { state.synthesize() }
                .keyboardShortcut(.return, modifiers: .command)
            Button("播放 / 暂停结果") { if let t = state.lastTake { state.player.toggle(t.wavURL) } }
            Divider()
            Button("角色快速切换…") { state.tab = .studio; state.showVoiceSwitcher = true }
                .keyboardShortcut("k", modifiers: .command)
            Button("搜索角色") { state.showSidebar = true; state.focusSearch = true }
                .keyboardShortcut("f", modifiers: .command)
            Button("最近作品") { withAnimation(Theme.animation) { state.showTakesPanel.toggle() } }
                .keyboardShortcut("y", modifiers: .command)
        }
        CommandGroup(after: .sidebar) {
            ForEach(NavTab.allCases) { t in
                Button(t.title) { state.select(tab: t) }
                    .keyboardShortcut(KeyEquivalent(Character("\(t.rawValue)")), modifiers: .command)
            }
            Divider()
            Button(state.showSidebar ? L("收起角色列表") : L("展开角色列表")) { withAnimation(Theme.animation) { state.showSidebar.toggle() } }
                .keyboardShortcut("\\", modifiers: .command)
            Button(state.showInspector ? L("收起音色样本面板") : L("展开音色样本面板")) { withAnimation(Theme.animation) { state.showInspector.toggle() } }
                .keyboardShortcut("\\", modifiers: [.command, .option])
        }
    }
}

extension AppState {
    func select(tab t: NavTab) {
        if t == .takes {
            if let u = paths.takesURL { NSWorkspace.shared.open(u) }
            return
        }
        tab = t
    }
}

extension Notification.Name {
    static let importScript = Notification.Name("IndexVoice.importScript")
}
