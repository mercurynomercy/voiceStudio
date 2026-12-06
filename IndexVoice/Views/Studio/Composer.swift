import SwiftUI

struct Composer: View {
    @Environment(AppState.self) private var app
    @State private var showAdvanced = false
    @State private var showEmotion = false

    static let languages: [(String, String)] = [("auto", L("自动")), ("zh", L("中文")), ("en", "English"), ("ja", "日本語"), ("es", "Español"), ("ar", "العربية")]

    var body: some View {
        @Bindable var app = app
        VStack(alignment: .leading, spacing: 12) {
            EmotionChipRow()

            HStack(spacing: 8) {
                HStack(spacing: 2) {
                    Menu {
                        ForEach(Self.languages, id: \.0) { l in
                            Button { app.params.language = l.0; app.persistParams() } label: {
                                if app.params.language == l.0 { Label(l.1, systemImage: "checkmark") } else { Text(l.1) }
                            }
                        }
                    } label: {
                        pill("character.bubble", Self.languages.first { $0.0 == app.params.language }?.1 ?? L("自动"), chevron: true)
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help("语言（英文 / 西班牙文建议手动指定）")

                    Menu {
                        Button { app.driveMode = .sampleAudio } label: {
                            if app.driveMode == .sampleAudio { Label("样本音频（默认）", systemImage: "checkmark") } else { Text(L("样本音频（默认）")) }
                        }
                        Button { app.driveMode = .vector } label: {
                            if app.driveMode == .vector { Label("情绪向量", systemImage: "checkmark") } else { Text(L("情绪向量")) }
                        }
                    } label: {
                        pill("waveform.path", app.driveMode == .sampleAudio ? L("样本音频") : L("情绪向量"), chevron: true)
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help("情绪驱动方式：样本音频 = 用角色的情绪样本做情绪参考（试听和最终效果一致）；情绪向量 = 直接传情绪名。样本缺失时自动回退到情绪向量。")

                    Button { showAdvanced.toggle() } label: { pill("slider.horizontal.3", L("高级参数"), active: showAdvanced) }
                        .buttonStyle(.plain)
                        .popover(isPresented: $showAdvanced, arrowEdge: .top) { AdvancedPopover() }

                    Button { showEmotion.toggle() } label: { pill("heart.text.square", L("情绪精调"), active: showEmotion || app.spec.isCustom) }
                        .buttonStyle(.plain)
                        .popover(isPresented: $showEmotion, arrowEdge: .top) { EmotionPopover() }
                }
                .padding(3)
                .background(RoundedRectangle(cornerRadius: Theme.rSmall + 2).fill(Theme.fieldBG))

                Spacer()
                synthButton
            }
        }
        .padding(16)
        .card(radius: Theme.rLarge, composer: true)
    }

    @ViewBuilder private var synthButton: some View {
        if let job = app.jobs.currentSynth {
            HStack(spacing: 10) {
                VStack(alignment: .trailing, spacing: 4) {
                    Text(app.jobs.synthProgress.total > 1
                         ? "生成中 \(app.jobs.synthProgress.done)/\(app.jobs.synthProgress.total) 段…"
                         : "生成中…")
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text2)
                    ProgressView(value: Double(app.jobs.synthProgress.done), total: Double(max(1, app.jobs.synthProgress.total)))
                        .progressViewStyle(.linear).tint(Theme.accent).frame(width: 140)
                }
                .help("角色：\(job.voice.name)")
                Button("取消") { app.jobs.cancelSynth() }.buttonStyle(.ghost)
            }
        } else {
            Button { app.synthesize() } label: {
                HStack(spacing: 8) {
                    Image(systemName: "play.fill")
                    Text("合成音频")
                    Text("⌘ ↵").font(.system(size: 11)).opacity(0.75)
                }
            }
            .buttonStyle(.primary)
            .disabled(!app.canSynthesize)
            .help(app.synthDisabledReason ?? (app.backend.status.isReady ? L("合成（⌘↵）") : L("后端启动中，任务会在就绪后开始")))
        }
    }

    private func pill(_ icon: String, _ title: String, chevron: Bool = false, active: Bool = false) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 12))
            Text(title).font(.system(size: 12))
            if chevron { Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)) }
        }
        .foregroundStyle(active ? Theme.accent : Theme.text)
        .padding(.horizontal, 9).frame(height: 26)
        .background(RoundedRectangle(cornerRadius: Theme.rSmall).fill(active ? Theme.card : .clear))
        .contentShape(Rectangle())
    }
}

/// [标准] [开心] … [平静] + 强度滑块
struct EmotionChipRow: View {
    @Environment(AppState.self) private var app

    var body: some View {
        @Bindable var app = app
        HStack(spacing: 8) {
            // 英文名更长：Chip 不截断，放不下时横向滚动（滑块始终可见）
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    if app.spec.isCustom {
                        customChip
                    }
                    EmotionChip(title: L("标准"), selected: app.spec == .standard, tooltip: L("不加情绪，跟随参考音频的语气（键 0）")) {
                        app.spec = .standard
                    }
                    ForEach(Array(Emotion.allCases.enumerated()), id: \.element) { i, e in
                        chip(e, key: i + 1)
                    }
                }
                .padding(.vertical, 2)
            }
            .fixedSize(horizontal: false, vertical: true)
            alphaSlider
        }
    }

    private func chip(_ e: Emotion, key: Int) -> some View {
        let v = app.selectedVoice
        let sample = v?.sampleURL(e)
        let generating = v.map { app.jobs.isPending(voice: $0.name, emotion: e) } ?? false
        let state: EmotionChip.ChipState = generating ? .generating : (sample == nil ? .missing : .ready)
        let item = v?.manifest?[e]
        var tip = String(localized: "\(e.name)（键 \(key)）")
        if let item { tip += String(localized: "\n样本：\(item.text)") } else if !generating { tip += L("\n样本未生成，点击 ▷ 外的区域选择；点虚线 Chip 两次排队生成") }
        return EmotionChip(
            title: e.name, emotion: e, selected: app.spec == .preset(e), state: state,
            userReplaced: item?.isUser == true, showPlay: true,
            isPlaying: app.player.isPlaying(sample), tooltip: tip,
            action: {
                if state == .missing, app.spec == .preset(e), let v, v.hasRef {
                    app.jobs.enqueueSamples(voice: v.name, emotions: [e])     // 未生成：再次点击即排队生成
                }
                app.spec = .preset(e)
            },
            onPlay: { if let sample { app.player.toggle(sample) } }
        )
    }

    private var customChip: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(customFill)
                .frame(width: 8, height: 8)
            Text("自定义 · \(app.spec.shortLabel)").font(.system(size: 12, weight: .semibold)).lineLimit(1)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 11).frame(height: 28)
        .background(Capsule().fill(Theme.text))
        .help("情绪精调已生效；点击任意 Chip 退出精调")
    }

    private var customFill: AnyShapeStyle {
        if case .mix(let m) = app.spec {
            let colors = m.keys.compactMap(Emotion.init(rawValue:)).map(\.solidColor)
            return AnyShapeStyle(AngularGradient(colors: colors.count > 1 ? colors : colors + colors, center: .center))
        }
        return AnyShapeStyle(Theme.accent)
    }

    private var alphaSlider: some View {
        @Bindable var app = app
        let warn = app.emoAlpha > 0.8
        return HStack(spacing: 6) {
            Text("强度").font(Theme.caption).foregroundStyle(Theme.text2)
            Slider(value: $app.emoAlpha, in: 0...1, step: 0.05)
                .controlSize(.small).frame(width: 90)
                .tint(warn ? Theme.warning : Theme.accent)
            Text(String(format: "%.2f", app.emoAlpha)).font(Theme.mono(11))
                .foregroundStyle(warn ? Theme.warning : Theme.text2).frame(width: 32)
        }
        .help(warn ? L("情绪强度 > 0.8 可能失真") : L("情绪强度 emo_alpha（默认 0.6，建议 ≤ 0.8）"))
        .disabled(app.spec == .standard)
        .opacity(app.spec == .standard ? 0.5 : 1)
    }
}
