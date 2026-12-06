import AppKit
import SwiftUI

/// 圆形头像：有 avatar 用图片，否则浅蓝底 + 蓝色首字
struct AvatarView: View {
    let voice: Voice?
    var size: CGFloat = 32

    var body: some View {
        ZStack {
            Circle().fill(Theme.avatarBG)
            if let u = voice?.avatarURL, let img = AvatarImageCache.shared.image(u, mod: voice?.avatarModDate) {
                Image(nsImage: img).resizable().scaledToFill()
            } else {
                Text(voice.map(\.initials) ?? "?")
                    .font(.system(size: size * 0.36, weight: .semibold))
                    .foregroundStyle(Theme.avatarFG)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .opacity(voice?.hasRef == false ? 0.5 : 1)
    }
}

final class AvatarImageCache {
    static let shared = AvatarImageCache()
    private var cache: [String: NSImage] = [:]
    func image(_ u: URL, mod: Date?) -> NSImage? {
        let key = u.path + "\(mod?.timeIntervalSince1970 ?? 0)"
        if let i = cache[key] { return i }
        guard let i = NSImage(contentsOf: u) else { return nil }
        cache[key] = i
        return i
    }
}

/// 情绪 Chip（未选中：浅底 + 深字；选中：实色底 + 白字）
struct EmotionChip: View {
    let title: String
    var emotion: Emotion?
    var selected: Bool
    var state: ChipState = .ready
    var userReplaced = false
    var showPlay = false
    var isPlaying = false
    var tooltip: String?
    var action: () -> Void
    var onPlay: (() -> Void)?

    enum ChipState { case ready, missing, generating }
    @State private var hovering = false

    private var light: Color { emotion?.lightColor ?? Theme.fieldBG }
    private var solid: Color { emotion?.solidColor ?? Theme.text }

    var body: some View {
        HStack(spacing: 4) {
            if state == .generating { ProgressView().controlSize(.mini).scaleEffect(0.7).frame(width: 10, height: 10) }
            Text(title).font(.system(size: 12, weight: selected ? .semibold : .medium))
                .lineLimit(1).fixedSize()
            if showPlay && (hovering || isPlaying) && state == .ready, let onPlay {
                Button(action: onPlay) {
                    Image(systemName: isPlaying ? "stop.fill" : "play.fill").font(.system(size: 8))
                }
                .buttonStyle(.plain)
                .help("试听情绪样本")
            }
        }
        .foregroundStyle(selected ? .white : (emotion == nil ? Theme.text : solid.mix(Theme.text, 0.35)))
        .padding(.horizontal, 11).frame(height: 28)
        .background(Capsule().fill(selected ? solid : light))
        .overlay {
            if state == .missing && !selected {
                Capsule().strokeBorder(solid.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
            }
        }
        .overlay(alignment: .topTrailing) {
            if userReplaced { Circle().fill(Theme.accent).frame(width: 6, height: 6).offset(x: -2, y: 1) }
        }
        .contentShape(Capsule())
        .onTapGesture(perform: action)
        .onHover { hovering = $0 }
        .help(tooltip ?? "")
        .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

extension Color {
    /// 简单线性混合（用于“深字”）
    func mix(_ other: Color, _ t: Double) -> Color {
        let a = NSColor(self).usingColorSpace(.sRGB) ?? .black
        let b = NSColor(other).usingColorSpace(.sRGB) ?? .black
        return Color(.sRGB,
                     red: a.redComponent * (1 - t) + b.redComponent * t,
                     green: a.greenComponent * (1 - t) + b.greenComponent * t,
                     blue: a.blueComponent * (1 - t) + b.blueComponent * t)
    }
}

/// 情绪胶囊（只读，小号）
struct EmotionTag: View {
    let label: String
    var emotion: Emotion?
    var body: some View {
        Text(label)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(emotion?.solidColor ?? Theme.text2)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Capsule().fill(emotion?.lightColor ?? Theme.fieldBG))
    }
}

/// 圆形播放按钮
struct PlayButton: View {
    var playing: Bool
    var size: CGFloat = 32
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: playing ? "pause.fill" : "play.fill")
                .font(.system(size: size * 0.38, weight: .semibold))
                .foregroundStyle(.white)
                .offset(x: playing ? 0 : 1)
                .frame(width: size, height: size)
                .background(Circle().fill(Theme.accent))
        }
        .buttonStyle(.plain)
    }
}

/// 小进度环（「3/8」）
struct ProgressRing: View {
    var done: Int
    var total: Int
    var size: CGFloat = 16
    var body: some View {
        HStack(spacing: 3) {
            ZStack {
                Circle().stroke(Theme.divider, lineWidth: 2)
                Circle().trim(from: 0, to: total > 0 ? CGFloat(done) / CGFloat(total) : 0)
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: size, height: size)
            Text("\(done)/\(total)").font(Theme.mono(10)).foregroundStyle(Theme.text2)
        }
    }
}

/// 胶囊分段控件
struct PillSegmented<T: Hashable>: View {
    let items: [(T, String)]
    @Binding var selection: T
    var body: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.0) { item in
                Text(item.1)
                    .font(.system(size: 12, weight: selection == item.0 ? .semibold : .regular))
                    .foregroundStyle(selection == item.0 ? Theme.text : Theme.text2)
                    .frame(maxWidth: .infinity).frame(height: 24)
                    .background(Capsule().fill(selection == item.0 ? Theme.card : .clear)
                        .shadow(color: .black.opacity(selection == item.0 ? 0.06 : 0), radius: 1, y: 1))
                    .contentShape(Capsule())
                    .onTapGesture { withAnimation(.easeOut(duration: 0.15)) { selection = item.0 } }
            }
        }
        .padding(2)
        .background(Capsule().fill(Theme.fieldBG))
    }
}

/// 搜索框
struct SearchField: View {
    @Binding var text: String
    var placeholder = L("搜索")
    var focused: FocusState<Bool>.Binding?
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Theme.text3)
            Group {
                if let focused {
                    TextField(placeholder, text: $text).focused(focused)
                } else {
                    TextField(placeholder, text: $text)
                }
            }
            .textFieldStyle(.plain).font(.system(size: 13))
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.text3) }
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10).frame(height: 30)
        .background(RoundedRectangle(cornerRadius: Theme.rSmall).fill(Theme.fieldBG))
    }
}

/// 图标按钮（18pt 线性图标，次文字色，激活主色）
struct IconButton: View {
    let icon: String
    var active = false
    var help: String = ""
    var size: CGFloat = 28
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15))
                .foregroundStyle(active ? Theme.accent : Theme.text2)
                .frame(width: size, height: size)
                .background(RoundedRectangle(cornerRadius: Theme.rSmall).fill(active ? Theme.accentLight : hovering ? Theme.hover : .clear))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
    }
}

/// 卡片标题
struct SectionTitle: View {
    let title: String
    var icon: String?
    var body: some View {
        HStack(spacing: 6) {
            if let icon { Image(systemName: icon).foregroundStyle(Theme.text2) }
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
        }
    }
}

/// 右上角 toast
struct ToastView: View {
    let n: AppNotification
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: n.kind.icon).foregroundStyle(n.kind.color).font(.system(size: 15))
            VStack(alignment: .leading, spacing: 2) {
                Text(n.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                if !n.detail.isEmpty {
                    Text(n.detail).font(.system(size: 12)).foregroundStyle(Theme.text2).lineLimit(4)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(width: 320)
        .card(radius: Theme.rMedium, composer: true)
    }
}

extension AppNotification.Kind {
    var icon: String {
        switch self {
        case .success: "checkmark.circle.fill"
        case .info: "info.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .error: "xmark.octagon.fill"
        }
    }
    var color: Color {
        switch self {
        case .success: Theme.success
        case .info: Theme.accent
        case .warning: Theme.warning
        case .error: Theme.error
        }
    }
}

/// 文件拖放工具
enum DropUtil {
    static func urls(from providers: [NSItemProvider], completion: @escaping @MainActor ([URL]) -> Void) -> Bool {
        let group = DispatchGroup()
        let box = URLBox()
        for p in providers where p.hasItemConformingToTypeIdentifier("public.file-url") {
            group.enter()
            _ = p.loadObject(ofClass: URL.self) { u, _ in
                if let u { box.append(u) }
                group.leave()
            }
        }
        group.notify(queue: .main) { MainActor.assumeIsolated { completion(box.all) } }
        return true
    }
}

nonisolated final class URLBox: @unchecked Sendable {
    private var items: [URL] = []
    private let lock = NSLock()
    func append(_ u: URL) { lock.lock(); items.append(u); lock.unlock() }
    var all: [URL] { lock.lock(); defer { lock.unlock() }; return items }
}

enum Panels {
    static func chooseDirectory(title: String, start: URL? = nil) -> URL? {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        p.allowsMultipleSelection = false
        p.message = title; p.prompt = L("选择")
        if let start { p.directoryURL = FileManager.default.fileExists(atPath: start.path) ? start : start.deletingLastPathComponent() }
        return p.runModal() == .OK ? p.url : nil
    }

    static func chooseFile(types: [String], title: String) -> URL? {
        let p = NSOpenPanel()
        p.canChooseFiles = true; p.canChooseDirectories = false; p.allowsMultipleSelection = false
        p.allowedContentTypes = types.compactMap { .init(filenameExtension: $0) }
        p.message = title
        return p.runModal() == .OK ? p.url : nil
    }

    static let audioTypes = ["wav", "mp3", "m4a", "flac", "aiff", "aif", "caf"]
    static let imageTypes = ["png", "jpg", "jpeg", "webp", "heic"]
}

/// 头像处理：缩放裁剪为 512×512 PNG
enum AvatarWriter {
    static func write(_ src: URL, to voiceDir: URL) throws {
        let attrs = try FileManager.default.attributesOfItem(atPath: src.path)
        if let s = attrs[.size] as? Int, s > 5 * 1024 * 1024 { throw APIError(message: L("图片超过 5MB")) }
        guard let img = NSImage(contentsOf: src) else { throw APIError(message: L("无法读取图片")) }
        try write(img, to: voiceDir)
    }

    static func write(_ img: NSImage, to voiceDir: URL) throws {
        let side: CGFloat = 512
        guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw APIError(message: L("无法读取图片")) }
        let w = CGFloat(cg.width), h = CGFloat(cg.height)
        let s = min(w, h)
        let crop = cg.cropping(to: CGRect(x: (w - s) / 2, y: (h - s) / 2, width: s, height: s)) ?? cg
        guard let ctx = CGContext(data: nil, width: Int(side), height: Int(side), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw APIError(message: L("图片处理失败")) }
        ctx.interpolationQuality = .high
        ctx.draw(crop, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let out = ctx.makeImage() else { throw APIError(message: L("图片处理失败")) }
        let rep = NSBitmapImageRep(cgImage: out)
        guard let data = rep.representation(using: .png, properties: [:]) else { throw APIError(message: L("图片处理失败")) }
        for ext in ["jpg", "jpeg", "webp"] { try? FileManager.default.removeItem(at: voiceDir.appendingPathComponent("avatar.\(ext)")) }
        try data.write(to: voiceDir.appendingPathComponent("avatar.png"), options: .atomic)
    }
}
