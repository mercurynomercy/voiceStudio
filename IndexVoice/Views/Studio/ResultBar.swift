import SwiftUI

/// 合成完成后在 Composer 上方滑出（高 64pt）
struct ResultBar: View {
    @Environment(AppState.self) private var app
    let take: Take

    var body: some View {
        let url = take.wavURL
        HStack(spacing: 12) {
            PlayButton(playing: app.player.isPlaying(url), size: 36) { app.player.toggle(url) }
            WaveformView(url: url, bars: 100, height: 30, progress: app.player.fraction(for: url)) { f in
                app.player.seek(url, fraction: f)
            }
            Text("\(AudioPlayer.formatTime(app.player.time(for: url))) / \(AudioPlayer.formatTime(take.record.durationS))")
                .font(Theme.mono(11)).foregroundStyle(Theme.text2).fixedSize()
            EmotionTag(label: take.record.emotionLabel, emotion: take.emotion)
            Divider().frame(height: 22)
            Button { app.export(take) } label: { Label("导出", systemImage: "square.and.arrow.up") }
                .buttonStyle(.ghost).help("导出（⌘S）")
            IconButton(icon: "folder", help: L("在 Finder 中显示")) { app.reveal(url) }
            IconButton(icon: "arrow.clockwise", help: L("重新生成（同参数，换 seed）")) { app.regenerate(take) }
            IconButton(icon: isFav ? "heart.fill" : "heart", active: isFav, help: L("收藏")) {
                app.takes.toggleFavorite(take)
                if let t = app.takes.takes.first(where: { $0.id == take.id }) { app.lastTake = t }
            }
            IconButton(icon: "xmark", help: L("关闭")) { withAnimation { app.showResultBar = false } }
        }
        .padding(.horizontal, 14)
        .frame(height: 64)
        .card(radius: Theme.rMedium)
    }

    private var isFav: Bool { app.takes.takes.first { $0.id == take.id }?.record.favorite ?? take.record.favorite }
}
