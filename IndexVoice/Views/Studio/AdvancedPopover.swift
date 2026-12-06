import SwiftUI

struct AdvancedPopover: View {
    @Environment(AppState.self) private var app

    var body: some View {
        @Bindable var app = app
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("高级参数").font(.system(size: 14, weight: .semibold))
                Spacer()
                Text("按角色记忆").font(Theme.caption).foregroundStyle(Theme.text3)
            }

            // duration_factor 越大越慢 → UI 上「语速」反向映射：滑块值 = 1 / factor
            row(L("语速")) {
                VStack(spacing: 2) {
                    Slider(value: Binding(get: { 1 / app.params.durationFactor },
                                          set: { app.params.durationFactor = (1 / $0 * 100).rounded() / 100 }),
                           in: 0.5...2.0)
                        .controlSize(.small)
                    HStack {
                        Text("慢").font(Theme.caption)
                        Spacer()
                        Text(String(format: L("时长倍率 ×%.2f"), app.params.durationFactor)).font(Theme.mono(10))
                        Spacer()
                        Text("快").font(Theme.caption)
                    }.foregroundStyle(Theme.text3)
                }
            }

            row(L("目标时长")) {
                HStack {
                    Toggle("", isOn: $app.params.targetDurationOn).toggleStyle(.switch).controlSize(.mini).labelsHidden()
                    TextField("", value: $app.params.targetDuration, format: .number.precision(.fractionLength(1)))
                        .textFieldStyle(.roundedBorder).frame(width: 60).disabled(!app.params.targetDurationOn)
                    Text("秒（保音高拉伸）").font(Theme.caption).foregroundStyle(Theme.text3)
                }
            }

            row("temperature") { sliderVal($app.params.temperature, 0.1...1.5, "%.2f") }

            row("seed") {
                HStack(spacing: 6) {
                    TextField("", value: $app.params.seed, format: .number.grouping(.never))
                        .textFieldStyle(.roundedBorder).frame(width: 80)
                    Button { app.params.seed = Int.random(in: 1...99_999) } label: { Image(systemName: "dice") }
                        .buttonStyle(.ghost).help("随机")
                    Button { app.params.seedLocked.toggle() } label: {
                        Image(systemName: app.params.seedLocked ? "lock.fill" : "lock.open")
                    }
                    .buttonStyle(.ghost(active: app.params.seedLocked))
                    .help(app.params.seedLocked ? L("已锁定：每次合成使用相同 seed") : L("未锁定：每次合成随机 seed"))
                }
            }

            row("diffusion steps") {
                HStack {
                    Slider(value: Binding(get: { Double(app.params.diffusionSteps) }, set: { app.params.diffusionSteps = Int($0) }), in: 4...32, step: 1)
                        .controlSize(.small)
                    Text("\(app.params.diffusionSteps)").font(Theme.mono(11)).frame(width: 34)
                }
            }

            row("cfg rate") { sliderVal($app.params.cfgRate, 0...1.5, "%.2f") }

            row("max tokens") {
                TextField("", value: $app.params.maxTokens, format: .number.grouping(.never))
                    .textFieldStyle(.roundedBorder).frame(width: 80)
            }

            Toggle("文本规范化", isOn: $app.params.textNormalization).toggleStyle(.switch).controlSize(.small)
            Toggle("流式分段生成", isOn: $app.params.streaming).toggleStyle(.switch).controlSize(.small)
                .help("使用 /generate/stream，按句完成后推送；与目标时长不兼容")

            HStack {
                Spacer()
                Button("恢复默认") {
                    let lang = app.params.language
                    app.params = GenParams(); app.params.language = lang
                }
                .buttonStyle(.ghost)
            }
        }
        .font(.system(size: 12))
        .padding(16)
        .frame(width: 340)
        .onDisappear { app.persistParams() }
    }

    private func row<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).foregroundStyle(Theme.text2).frame(width: 96, alignment: .leading)
            c()
        }
    }

    private func sliderVal(_ b: Binding<Double>, _ r: ClosedRange<Double>, _ fmt: String) -> some View {
        HStack {
            Slider(value: b, in: r).controlSize(.small)
            Text(String(format: fmt, b.wrappedValue)).font(Theme.mono(11)).frame(width: 34)
        }
    }
}
