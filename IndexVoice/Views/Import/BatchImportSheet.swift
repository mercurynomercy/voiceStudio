import AppKit
import SwiftUI

/// 批量导入：目录里每个子文件夹（wav + txt + 图片）= 一个角色，按扩展名自动识别
struct BatchImportSheet: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    let dir: URL

    struct Candidate: Identifiable {
        var id: URL { dir }
        var dir: URL
        var audio: URL?
        var text: URL?
        var image: URL?
        var name: String
        var include = true
        var status = ""
    }

    @State private var items: [Candidate] = []
    @State private var running = false
    @State private var autoGenerate = true

    static func candidates(in root: URL) -> [Candidate] {
        let fm = FileManager.default
        let subs = ((try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        return subs.compactMap(candidate(for:)).sorted { $0.name < $1.name }
    }

    static func candidate(for d: URL) -> Candidate? {
        let files = (try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        func pick(_ exts: [String], prefer: String) -> URL? {
            let m = files.filter { exts.contains($0.pathExtension.lowercased()) }
            return m.first { $0.deletingPathExtension().lastPathComponent.lowercased().hasPrefix(prefer) } ?? m.first
        }
        guard let a = pick(Panels.audioTypes, prefer: "ref") else { return nil }
        return Candidate(dir: d, audio: a, text: pick(["txt"], prefer: "ref"), image: pick(Panels.imageTypes, prefer: "avatar"), name: d.lastPathComponent)
    }

    static func prefill(from d: URL) -> ImportPrefill {
        guard let c = candidate(for: d) else { return ImportPrefill(name: d.lastPathComponent) }
        return ImportPrefill(audio: c.audio, text: c.text.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "", avatar: c.image, name: c.name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("批量导入角色").font(.system(size: 16, weight: .semibold))
            Text(dir.path).font(Theme.mono(11)).foregroundStyle(Theme.text3).lineLimit(1).truncationMode(.middle)
            List {
                ForEach($items) { $c in
                    HStack {
                        Toggle("", isOn: $c.include).labelsHidden().disabled(running)
                        TextField("", text: $c.name).textFieldStyle(.plain).font(.system(size: 13, weight: .medium)).frame(width: 140)
                        Text([c.audio?.lastPathComponent, c.text?.lastPathComponent, c.image?.lastPathComponent].compactMap { $0 }.joined(separator: " · "))
                            .font(Theme.caption).foregroundStyle(Theme.text3).lineLimit(1)
                        Spacer()
                        Text(c.status).font(Theme.caption).foregroundStyle(c.status.hasPrefix("✓") ? Theme.success : c.status.isEmpty ? Theme.text3 : Theme.error)
                    }
                }
            }
            .frame(height: 300)
            Toggle("自动生成 8 种情绪样本", isOn: $autoGenerate)
            HStack {
                Text("将导入 \(items.filter(\.include).count) 个角色（完整音频，不裁剪；超过 15 秒的部分不会用于克隆）")
                    .font(Theme.caption).foregroundStyle(Theme.text2)
                Spacer()
                Button(running ? L("关闭") : L("取消")) { dismiss() }
                Button("开始导入") { start() }.buttonStyle(.primary).disabled(running || items.allSatisfy { !$0.include })
            }
        }
        .padding(24).frame(width: 640)
        .onAppear { items = Self.candidates(in: dir); autoGenerate = app.paths.config.autoGenerateSamples }
    }

    private func start() {
        guard let root = app.paths.voicesURL else { return }
        running = true
        Task {
            for i in items.indices where items[i].include {
                let c = items[i]
                guard let audio = c.audio else { continue }
                let dur = AudioTrimmer.duration(audio)
                var meta = VoiceMeta(displayName: c.name)
                meta.language = "zh"
                let input = VoiceImporter.Input(
                    name: c.name, audio: audio, trim: dur > 15 ? 0...15 : nil,
                    text: c.text.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "",
                    avatar: c.image.flatMap(NSImage.init(contentsOf:)), meta: meta)
                do {
                    _ = try await VoiceImporter.create(input, in: root)
                    app.library.reload(c.name)
                    if autoGenerate { app.jobs.enqueueSamples(voice: c.name) }
                    items[i].status = L("✓ 已导入")
                } catch {
                    items[i].status = error.localizedDescription
                }
            }
            app.notify(.success, L("批量导入完成"), String(localized: "\(items.filter { $0.status.hasPrefix("✓") }.count) 个角色"))
        }
    }
}
