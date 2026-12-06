#if DEBUG
import AppKit
import SwiftUI

/// 仅 Debug：通过分布式通知让 App 把自己的窗口渲染成 PNG（不需要屏幕录制权限），
/// 并执行少量导航命令，便于开发时对照截图。
///   local.indexvoice.debug  object = "snapshot:/path.png" | "tab:1..6" | "text:…" | "synth" | "inspector" | "takes" | "select:角色名" | "key:<window>"
enum DebugHooks {
    nonisolated(unsafe) private static var observer: NSObject?
    private static var debugRecorder: Recorder?

    /// 轮询 ~/Library/Application Support/IndexVoice/debug-cmd.txt（每行一条命令，执行后删除）
    static func install(_ app: AppState) {
        guard observer == nil else { return }
        observer = NSObject()
        let url = PathsStore.appSupport.appendingPathComponent("debug-cmd.txt")
        Task { @MainActor in
            while true {
                try? await Task.sleep(for: .milliseconds(400))
                guard let s = try? String(contentsOf: url, encoding: .utf8) else { continue }
                try? FileManager.default.removeItem(at: url)
                for line in s.split(separator: "\n") { handle(String(line), app); try? await Task.sleep(for: .milliseconds(300)) }
            }
        }
    }

    static func handle(_ cmd: String, _ app: AppState) {
        let parts = cmd.split(separator: ":", maxSplits: 1).map(String.init)
        let arg = parts.count > 1 ? parts[1] : ""
        switch parts.first {
        case "snapshot": snapshot(to: arg)
        case "tab": if let i = Int(arg), let t = NavTab(rawValue: i) { app.tab = t }
        case "text": app.scriptText = arg
        case "synth": app.synthesize()
        case "inspector": app.showInspector.toggle()
        case "takes": app.showTakesPanel.toggle()
        case "select": app.selectedVoiceName = arg
        case "emotion": app.spec = Emotion(rawValue: arg).map { .preset($0) } ?? .standard
        case "import": app.importPrefill = ImportPrefill()
        case "setup": app.showSetupWizard.toggle()
        case "samples": if let v = app.selectedVoice { app.generateSamples(for: v) }
        case "finish-setup":
            app.paths.finalizeSetup(); app.applyPaths(); app.backend.start(); app.showSetupWizard = false
        case "status":
            let err = ""   // 不在主线程读用户目录（~/Documents 可能触发隐私授权并阻塞）
            let d: [String: Any] = ["backend": app.backend.status.label, "port": app.backend.port,
                                    "voices": app.library.voices.map(\.name), "root": app.library.rootURL?.path ?? "",
                                    "readError": err, "takes": app.takes.takes.count,
                                    "cache": app.library.cacheStates.mapValues { "\($0)" },
                                    "synth": app.jobs.currentSynth?.text ?? "", "samples": app.jobs.sampleQueue.count,
                                    "currentSample": app.jobs.currentSample.map { "\($0.voiceName)/\($0.emotion.rawValue)" } ?? "",
                                    "notifications": app.notifications.prefix(5).map { "\($0.title): \($0.detail)" }]
            if let data = try? JSONSerialization.data(withJSONObject: d, options: [.prettyPrinted]) {
                try? data.write(to: PathsStore.appSupport.appendingPathComponent("debug-status.json"))
            }
        case "record":
            // record:/path.wav —— 倒数 3 秒 + 录 3 秒，写结果到 path 和 path.txt
            let r = Recorder()
            debugRecorder = r
            r.startWithCountdown()
            Task {
                try? await Task.sleep(for: .seconds(6.5))
                var msg = "state=\(r.state) err=\(r.errorMessage ?? "-") denied=\(r.permissionDenied) elapsed=\(r.elapsed) levelDB=\(r.levelDB)"
                if r.state == .recording {
                    do { _ = try r.stop(to: URL(fileURLWithPath: arg)); msg += " saved" } catch { msg += " stopError=\(error)" }
                }
                try? msg.write(toFile: arg + ".txt", atomically: true, encoding: .utf8)
            }
        case "close-sheets":
            app.showSetupWizard = false; app.importPrefill = nil; app.editVoice = nil
        default: break
        }
    }

    static func snapshot(to path: String) {
        // 优先截取最上层的 sheet
        let windows = NSApp.windows.filter { $0.isVisible && $0.contentView != nil }
        guard let main = windows.first(where: { !$0.isSheet && $0.frame.width > 600 }) ?? windows.first else { return }
        let target = main.attachedSheet ?? main
        guard let view = target.contentView?.superview ?? target.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
#endif
