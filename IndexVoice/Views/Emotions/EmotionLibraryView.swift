import SwiftUI

/// 情绪库：行 = 角色，列 = 8 种情绪；横向对比同一情绪在不同角色上的效果
struct EmotionLibraryView: View {
    @Environment(AppState.self) private var app
    @State private var selection: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("情绪库").font(.system(size: 17, weight: .semibold))
                Text("\(app.library.voices.count) 个角色").font(Theme.caption).foregroundStyle(Theme.text3)
                Spacer()
                if !selection.isEmpty { Text("已选 \(selection.count)").font(Theme.caption).foregroundStyle(Theme.text2) }
                Button("补齐缺失的样本") { fillMissing() }.buttonStyle(.ghost).disabled(targets.isEmpty)
                Button("全部重新生成") { regenerateAll() }.buttonStyle(.ghost).disabled(targets.isEmpty)
            }
            .padding(.horizontal, 24).frame(height: 56)

            ScrollView([.vertical, .horizontal]) {
                Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 6) {
                    GridRow {
                        Toggle("", isOn: Binding(get: { !app.library.voices.isEmpty && selection.count == app.library.voices.count },
                                                 set: { selection = $0 ? Set(app.library.voices.map(\.name)) : [] }))
                            .labelsHidden()
                        Text("角色").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text2).frame(width: 150, alignment: .leading)
                        ForEach(Emotion.allCases) { e in
                            EmotionTag(label: e.name, emotion: e).frame(width: 96)
                        }
                    }
                    ForEach(app.library.sortedVoices) { v in
                        GridRow {
                            Toggle("", isOn: Binding(get: { selection.contains(v.name) }, set: { if $0 { selection.insert(v.name) } else { selection.remove(v.name) } }))
                                .labelsHidden()
                            HStack(spacing: 8) {
                                AvatarView(voice: v, size: 26)
                                Text(v.displayName).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                if let (d, t) = app.jobs.sampleProgress(voice: v.name) { ProgressRing(done: d, total: t, size: 12) }
                            }
                            .frame(width: 150, alignment: .leading)
                            ForEach(Emotion.allCases) { e in cell(v, e) }
                        }
                    }
                }
                .padding(24)
            }
        }
        .background(Theme.mainBG)
    }

    private var targets: [Voice] {
        selection.isEmpty ? app.library.voices.filter(\.hasRef) : app.library.voices.filter { selection.contains($0.name) && $0.hasRef }
    }

    private func fillMissing() {
        for v in targets {
            let missing = Emotion.allCases.filter { v.sampleURL($0) == nil }
            if !missing.isEmpty { app.jobs.enqueueSamples(voice: v.name, emotions: missing) }
        }
    }

    private func regenerateAll() {
        for v in targets { app.generateSamples(for: v) }
    }

    private func cell(_ v: Voice, _ e: Emotion) -> some View {
        let url = v.sampleURL(e)
        let item = v.manifest?[e]
        let pending = app.jobs.isPending(voice: v.name, emotion: e)
        return HStack(spacing: 6) {
            if pending {
                ProgressView().controlSize(.small).scaleEffect(0.7)
                Text(app.jobs.isRunning(voice: v.name, emotion: e) ? L("生成中") : L("排队")).font(Theme.caption).foregroundStyle(Theme.text3)
            } else if let url {
                Button { app.player.toggle(url) } label: {
                    Image(systemName: app.player.isPlaying(url) ? "stop.fill" : "play.fill").font(.system(size: 10))
                        .foregroundStyle(e.solidColor).frame(width: 24, height: 24).background(Circle().fill(e.lightColor))
                }.buttonStyle(.plain)
                Text(item?.isUser == true ? L("用户替换") : L("已生成")).font(Theme.caption).foregroundStyle(item?.isUser == true ? Theme.accent : Theme.text2)
            } else {
                Button { app.jobs.enqueueSamples(voice: v.name, emotions: [e]) } label: {
                    Text("缺失").font(Theme.caption).foregroundStyle(Theme.text3)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .overlay(Capsule().strokeBorder(Theme.text3, style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
                }.buttonStyle(.plain).disabled(!v.hasRef).help("点击生成")
            }
        }
        .frame(width: 96, height: 36, alignment: .leading)
        .padding(.horizontal, 6)
        .background(RoundedRectangle(cornerRadius: Theme.rSmall).fill(Theme.panelBG))
        .help(item?.text ?? "")
    }
}
