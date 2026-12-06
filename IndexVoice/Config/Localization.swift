import AppKit

/// 运行时本地化查找（用于非 SwiftUI 字面量的普通 String：通知、错误、枚举标题等）。
/// 中文原文即 key，英文翻译在 Localizable.xcstrings。
nonisolated func L(_ key: String) -> String {
    Bundle.main.localizedString(forKey: key, value: key, table: nil)
}

/// 带 printf 格式的本地化（key 中保留 %@ / %.1f 等占位符）
nonisolated func LF(_ key: String, _ args: CVarArg...) -> String {
    String(format: L(key), arguments: args)
}

/// 界面语言。写入本 App 的 AppleLanguages，重启后生效（macOS 标准做法）。
nonisolated enum UILanguage: String, CaseIterable, Identifiable, Sendable {
    case zhHans = "zh-Hans", en, system
    var id: String { rawValue }

    /// 选项名始终用各自语言显示，避免切错后看不懂
    var title: String {
        switch self {
        case .zhHans: "简体中文"
        case .en: "English"
        case .system: L("跟随系统")
        }
    }

    static let defaultsKey = "IndexVoice.uiLanguage"

    static var current: UILanguage {
        UserDefaults.standard.string(forKey: defaultsKey).flatMap(UILanguage.init(rawValue:)) ?? .zhHans
    }

    /// 启动最早期调用：在任何本地化查找之前设定 AppleLanguages
    static func applyAtLaunch() {
        apply(current)
    }

    static func apply(_ l: UILanguage) {
        let d = UserDefaults.standard
        d.set(l.rawValue, forKey: defaultsKey)
        switch l {
        case .system: d.removeObject(forKey: "AppleLanguages")
        default: d.set([l.rawValue], forKey: "AppleLanguages")
        }
    }

    /// 当前实际生效的语言（Bundle 已解析）
    static var effectiveIsEnglish: Bool {
        Bundle.main.preferredLocalizations.first?.hasPrefix("en") ?? false
    }

    /// 重启 App 使语言生效
    @MainActor static func relaunch() {
        let path = Bundle.main.bundlePath
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 1; open \"$0\"", path]
        try? p.run()
        NSApp.terminate(nil)
    }
}
