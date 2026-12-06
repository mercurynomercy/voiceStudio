import SwiftUI

/// 8 种情绪（顺序 = UI 顺序，键盘 1–8）
nonisolated enum Emotion: String, CaseIterable, Codable, Identifiable, Sendable {
    case happy, sad, angry, afraid, disgusted, melancholic, surprised, calm
    nonisolated var id: String { rawValue }

    var zh: String {
        switch self {
        case .happy: "开心"
        case .sad: "悲伤"
        case .angry: "愤怒"
        case .afraid: "害怕"
        case .disgusted: "厌恶"
        case .melancholic: "忧郁"
        case .surprised: "惊讶"
        case .calm: "平静"
        }
    }

    /// 界面显示名（随界面语言）；zh 保留为数据 / 剧本标签用
    var name: String { L(zh) }

    var lightColor: Color {
        switch self {
        case .happy: Color(hex: 0xFEF6DA)
        case .sad: Color(hex: 0xE6F0FF)
        case .angry: Color(hex: 0xFDE8E8)
        case .afraid: Color(hex: 0xF1E9FE)
        case .disgusted: Color(hex: 0xE7F6EC)
        case .melancholic: Color(hex: 0xE9EBFB)
        case .surprised: Color(hex: 0xFFEEDD)
        case .calm: Color(hex: 0xEEF0F3)
        }
    }

    var solidColor: Color {
        switch self {
        case .happy: Color(hex: 0xE0A800)
        case .sad: Color(hex: 0x3B82F6)
        case .angry: Color(hex: 0xDC2626)
        case .afraid: Color(hex: 0x8B5CF6)
        case .disgusted: Color(hex: 0x16A34A)
        case .melancholic: Color(hex: 0x4F46E5)
        case .surprised: Color(hex: 0xEA7A0C)
        case .calm: Color(hex: 0x64748B)
        }
    }

    /// 从中文或英文名解析（用于剧本标签 `[情绪:开心]`、`[角色|情绪]`）
    static func parse(_ s: String) -> Emotion? {
        let t = s.trimmingCharacters(in: .whitespaces).lowercased()
        if let e = Emotion(rawValue: t) { return e }
        return allCases.first { $0.zh == t || $0.name.lowercased() == t }
    }
}
