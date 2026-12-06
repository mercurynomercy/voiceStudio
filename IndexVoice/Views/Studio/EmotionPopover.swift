import SwiftUI

/// 情绪精调（覆盖 Chip 行的选择）：混合 / 外部参考音频 / 文字描述 / AI 自动
struct EmotionPopover: View {
    @Environment(AppState.self) private var app
    @State private var mode = 0
    @State private var mix: [String: Double] = [:]
    @State private var refPath = ""
    @State private var text = ""
    @State private var dropTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("情绪精调").font(.system(size: 14, weight: .semibold))
            PillSegmented(items: [(0, L("混合")), (1, L("外部参考")), (2, L("文字描述")), (3, L("AI 自动"))], selection: $mode)

            Group {
                switch mode {
                case 0: mixView
                case 1: refView
                case 2: textView
                default:
                    Text("由 Qwen 情绪模型根据台词自动判断情绪（auto-qwen）。首次使用需加载 Qwen 模型。")
                        .font(Theme.body).foregroundStyle(Theme.text2)
                }
            }
            .frame(minHeight: 120, alignment: .top)

            HStack {
                Button("重置") { mix = [:]; refPath = ""; text = ""; app.spec = .standard }.buttonStyle(.ghost)
                Spacer()
                Button("设为该角色默认") { apply(); app.setDefaultEmotion() }
                    .buttonStyle(.ghost).disabled(app.selectedVoice == nil)
                Button("应用") { apply() }.buttonStyle(.primary)
            }
        }
        .padding(16)
        .frame(width: 360)
        .onAppear(perform: load)
    }

    private var mixView: some View {
        VStack(alignment: .leading, spacing: 8) {
            FlowChips(selected: Set(mix.keys)) { e in
                if mix[e.rawValue] != nil { mix[e.rawValue] = nil } else { mix[e.rawValue] = 0.5 }
            }
            let total = mix.values.reduce(0, +)
            ForEach(Emotion.allCases.filter { mix[$0.rawValue] != nil }) { e in
                HStack {
                    Text(e.name).font(.system(size: 12, weight: .medium)).foregroundStyle(e.solidColor).frame(width: 34, alignment: .leading)
                    Slider(value: Binding(get: { mix[e.rawValue] ?? 0 }, set: { mix[e.rawValue] = $0 }), in: 0...1)
                        .controlSize(.small).tint(e.solidColor)
                    Text(String(format: "%.2f", total > 0 ? (mix[e.rawValue] ?? 0) / total : 0)).font(Theme.mono(11)).frame(width: 34)
                }
            }
            if !mix.isEmpty {
                Text("→ " + EmotionSpec.mixString(mix)).font(Theme.mono(10)).foregroundStyle(Theme.text3)
            }
        }
    }

    private var refView: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: Theme.rMedium)
                    .strokeBorder(dropTargeted ? Theme.accent : Theme.cardBorder, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    .background(RoundedRectangle(cornerRadius: Theme.rMedium).fill(dropTargeted ? Theme.accentLight : Theme.fieldBG))
                VStack(spacing: 4) {
                    Image(systemName: "waveform.badge.plus").font(.system(size: 20)).foregroundStyle(Theme.text2)
                    Text(refPath.isEmpty ? L("把任意 wav 拖到这里，或点击选择") : URL(fileURLWithPath: refPath).lastPathComponent)
                        .font(.system(size: 12)).foregroundStyle(refPath.isEmpty ? Theme.text3 : Theme.text)
                }
            }
            .frame(height: 90)
            .onTapGesture { if let u = Panels.chooseFile(types: Panels.audioTypes, title: L("选择情绪参考音频")) { refPath = u.path } }
            .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { p in DropUtil.urls(from: p) { if let u = $0.first { refPath = u.path } } }
            if !refPath.isEmpty {
                Button { app.player.toggle(URL(fileURLWithPath: refPath)) } label: { Label("试听", systemImage: "play.fill") }.buttonStyle(.ghost)
            }
        }
    }

    private var textView: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("例如：撒娇地、带点得意", text: $text, axis: .vertical)
                .textFieldStyle(.plain).lineLimit(2...4)
                .padding(8).background(RoundedRectangle(cornerRadius: Theme.rSmall).fill(Theme.fieldBG))
            Text("用 Qwen 情绪模型把描述转换成情绪向量（emo_text）。").font(Theme.caption).foregroundStyle(Theme.text3)
        }
    }

    private func load() {
        switch app.spec {
        case .mix(let m): mode = 0; mix = m
        case .externalRef(let p): mode = 1; refPath = p
        case .text(let t): mode = 2; text = t
        case .autoQwen: mode = 3
        case .preset(let e): mix = [e.rawValue: 1]
        case .standard: break
        }
    }

    private func apply() {
        switch mode {
        case 0: if !mix.isEmpty { app.spec = mix.count == 1 ? .preset(Emotion(rawValue: mix.keys.first!)!) : .mix(mix) }
        case 1: if !refPath.isEmpty { app.spec = .externalRef(refPath) }
        case 2: if !text.trimmingCharacters(in: .whitespaces).isEmpty { app.spec = .text(text) }
        default: app.spec = .autoQwen
        }
    }
}

/// 8 个可多选的情绪 Chip（两行）
struct FlowChips: View {
    var selected: Set<String>
    var toggle: (Emotion) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach([Array(Emotion.allCases.prefix(4)), Array(Emotion.allCases.suffix(4))], id: \.self) { row in
                HStack(spacing: 6) {
                    ForEach(row) { e in
                        EmotionChip(title: e.name, emotion: e, selected: selected.contains(e.rawValue)) { toggle(e) }
                    }
                }
            }
        }
    }
}
