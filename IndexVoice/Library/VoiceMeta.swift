import Foundation

/// 情绪设定（Chip 行 + 情绪精调 Popover）
nonisolated enum EmotionSpec: Codable, Hashable, Sendable {
    case standard                       // 跟随 ref.wav
    case preset(Emotion)                // Chip 单选
    case mix([String: Double])          // 混合（情绪向量）
    case externalRef(String)            // 外部情绪参考音频路径
    case text(String)                   // 文字描述（Qwen）
    case autoQwen                       // AI 自动

    var isCustom: Bool {
        switch self { case .standard, .preset: false; default: true }
    }

    var shortLabel: String {
        switch self {
        case .standard: L("标准")
        case .preset(let e): e.name
        case .mix(let m): m.sorted { $0.value > $1.value }.compactMap { Emotion(rawValue: $0.key)?.name }.joined(separator: "+")
        case .externalRef: L("外部参考")
        case .text(let t): "「\(t.prefix(8))」"
        case .autoQwen: L("AI 自动")
        }
    }

    var primaryEmotion: Emotion? {
        switch self {
        case .preset(let e): e
        case .mix(let m): m.max { $0.value < $1.value }.flatMap { Emotion(rawValue: $0.key) }
        default: nil
        }
    }

    static func mixString(_ m: [String: Double]) -> String {
        let total = m.values.reduce(0, +)
        guard total > 0 else { return "calm" }
        return Emotion.allCases.compactMap { e in
            guard let v = m[e.rawValue], v > 0 else { return nil }
            return "\(e.rawValue):\(String(format: "%.2f", v / total))"
        }.joined(separator: ",")
    }
}

/// meta.json 里的 defaultEmotion：{ "mode": "preset", "mix": {"happy":0.6}, "alpha": 0.6 }
nonisolated struct DefaultEmotion: Codable, Hashable, Sendable {
    var mode: String = "standard"   // standard | preset | mix | text | auto
    var mix: [String: Double] = [:]
    var text: String?
    var alpha: Double = 0.6

    var spec: EmotionSpec {
        switch mode {
        case "preset": if let e = mix.keys.first.flatMap(Emotion.init(rawValue:)) { return .preset(e) }; return .standard
        case "mix": return .mix(mix)
        case "text": return .text(text ?? "")
        case "auto": return .autoQwen
        default: return .standard
        }
    }

    init(mode: String = "standard", mix: [String: Double] = [:], text: String? = nil, alpha: Double = 0.6) {
        self.mode = mode; self.mix = mix; self.text = text; self.alpha = alpha
    }

    init(spec: EmotionSpec, alpha: Double) {
        self.alpha = alpha
        switch spec {
        case .standard, .externalRef: mode = "standard"
        case .preset(let e): mode = "preset"; mix = [e.rawValue: 1]
        case .mix(let m): mode = "mix"; mix = m
        case .text(let t): mode = "text"; text = t
        case .autoQwen: mode = "auto"
        }
    }
}

/// 高级参数（按角色记忆，存 meta.json 的 params）
nonisolated struct GenParams: Codable, Hashable, Sendable {
    var language = "auto"
    var durationFactor = 1.0
    var targetDurationOn = false
    var targetDuration = 5.0
    var temperature = 0.8
    var seed = 1234
    var seedLocked = false
    var diffusionSteps = 16
    var cfgRate = 0.7
    var maxTokens = 1500
    var textNormalization = true
    var streaming = false
}

nonisolated struct VoiceMeta: Codable, Hashable, Sendable {
    var displayName: String
    var language: String = "zh"
    var gender: String = ""
    var tags: [String] = []
    var notes: String = ""
    var defaultEmotion: DefaultEmotion?
    var favorite = false
    var createdAt: String = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withInternetDateTime])
    var params: GenParams?

    init(displayName: String) { self.displayName = displayName }

    // 宽松解码：手写的 meta.json 缺字段也能读
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? ""
        language = try c.decodeIfPresent(String.self, forKey: .language) ?? "zh"
        gender = try c.decodeIfPresent(String.self, forKey: .gender) ?? ""
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        defaultEmotion = try? c.decodeIfPresent(DefaultEmotion.self, forKey: .defaultEmotion)
        favorite = try c.decodeIfPresent(Bool.self, forKey: .favorite) ?? false
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
        params = try? c.decodeIfPresent(GenParams.self, forKey: .params)
    }
}

nonisolated func iso8601Now() -> String {
    ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withInternetDateTime])
}
