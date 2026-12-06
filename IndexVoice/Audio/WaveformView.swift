import SwiftUI

/// 波形缓存，避免重复解码。
/// 注意：peaks() 会在 View body 里调用，所以这里绝不能在 body 期间修改被观察的属性
/// （否则会破坏 SwiftUI 的 Observation 追踪并崩溃）。缓存本身不被观察，只有 version 被观察，
/// 而且 version 只在之后的 Task 中递增。
@Observable
final class WaveformCache {
    static let shared = WaveformCache()
    private(set) var version = 0
    @ObservationIgnored private var cache: [String: [Float]] = [:]
    @ObservationIgnored private var loading: Set<String> = []

    func peaks(_ url: URL, bars: Int) -> [Float]? {
        _ = version   // 注册依赖：解码完成后 version 改变 → 视图刷新
        let key = "\(url.path)#\(bars)#\(Self.mtime(url))"
        if let p = cache[key] { return p }
        if !loading.contains(key) {
            loading.insert(key)
            Task { @MainActor in
                let p = await Task.detached { AudioTrimmer.peaks(url, bars: bars) }.value
                self.cache[key] = p
                self.loading.remove(key)
                self.version &+= 1
            }
        }
        return nil
    }

    func invalidate(_ url: URL) {
        cache = cache.filter { !$0.key.hasPrefix(url.path + "#") }
        Task { @MainActor in self.version &+= 1 }
    }

    private static func mtime(_ u: URL) -> Int {
        Int(((try? FileManager.default.attributesOfItem(atPath: u.path))?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)
    }
}

/// Canvas 画约 120 根柱子；已播放部分为主色；点击跳转
struct WaveformView: View {
    let url: URL?
    var bars = 120
    var height: CGFloat = 36
    var progress: Double = 0
    var onSeek: ((Double) -> Void)?

    var body: some View {
        let peaks = url.flatMap { WaveformCache.shared.peaks($0, bars: bars) } ?? []
        Canvas { ctx, size in
            let n = peaks.isEmpty ? bars : peaks.count
            let gap: CGFloat = 1.5
            let w = max(1, (size.width - gap * CGFloat(n - 1)) / CGFloat(n))
            for i in 0..<n {
                let v = peaks.isEmpty ? 0.08 : CGFloat(peaks[i])
                let h = max(2, v * size.height)
                let x = CGFloat(i) * (w + gap)
                let rect = CGRect(x: x, y: (size.height - h) / 2, width: w, height: h)
                let played = Double(i) / Double(n) < progress
                ctx.fill(Path(roundedRect: rect, cornerRadius: w / 2), with: .color(played ? Theme.wavePlayed : Theme.waveIdle))
            }
        }
        .frame(height: height)
        .contentShape(Rectangle())
        .gesture(SpatialTapGesture().onEnded { _ in })
        .overlay(GeometryReader { geo in
            Color.clear.contentShape(Rectangle())
                .onTapGesture(coordinateSpace: .local) { loc in onSeek?(Double(loc.x / geo.size.width)) }
        })
    }
}

/// 带两个拖动手柄的裁剪波形（导入向导 / 编辑声音 / 录音页）
struct TrimWaveformView: View {
    let url: URL
    let duration: Double
    @Binding var start: Double
    @Binding var end: Double
    var playhead: Double = 0

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let x0 = duration > 0 ? w * start / duration : 0
            let x1 = duration > 0 ? w * end / duration : w
            ZStack(alignment: .leading) {
                WaveformView(url: url, bars: 160, height: geo.size.height, progress: duration > 0 ? playhead / duration : 0)
                Rectangle().fill(Color.white.opacity(0.7)).frame(width: max(0, x0))
                Rectangle().fill(Color.white.opacity(0.7)).frame(width: max(0, w - x1)).offset(x: x1)
                RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.accent, lineWidth: 2)
                    .frame(width: max(4, x1 - x0)).offset(x: x0)
                    .allowsHitTesting(false)
                handle.offset(x: x0 - 5).gesture(DragGesture().onChanged { g in
                    start = max(0, min(end - 1, Double(g.location.x / w) * duration))
                })
                handle.offset(x: x1 - 5).gesture(DragGesture().onChanged { g in
                    end = min(duration, max(start + 1, Double(g.location.x / w) * duration))
                })
            }
        }
    }

    private var handle: some View {
        RoundedRectangle(cornerRadius: 3).fill(Theme.accent).frame(width: 10)
            .overlay(Capsule().fill(.white).frame(width: 2, height: 14))
            .onHover { h in if h { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
    }
}
