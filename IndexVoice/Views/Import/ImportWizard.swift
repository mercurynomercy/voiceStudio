import AppKit
import SwiftUI

/// 导入向导（Sheet，四步）：参考音频 → 参考文本 → 头像 → 基本信息
struct ImportWizard: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    let prefill: ImportPrefill

    @State private var step = 0
    @State private var audio: URL?
    @State private var duration = 0.0
    @State private var trimStart = 0.0
    @State private var trimEnd = 0.0
    @State private var text = ""
    @State private var avatar: NSImage?
    @State private var name = ""
    @State private var language = "zh"
    @State private var gender = ""
    @State private var tags: [String] = []
    @State private var autoGenerate = true
    @State private var working = false
    @State private var error: String?
    @State private var dropTargeted = false

    private let steps = [L("参考音频"), L("参考文本"), L("头像"), L("基本信息")]

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            Group {
                switch step {
                case 0: audioStep
                case 1: textStep
                case 2: avatarStep
                default: infoStep
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(24)
            Divider()
            footer
        }
        .frame(width: 720, height: 560)
        .background(Theme.mainBG)
        .onAppear {
            step = prefill.startStep
            text = prefill.text
            name = prefill.name
            autoGenerate = app.paths.config.autoGenerateSamples
            if let a = prefill.avatar { avatar = NSImage(contentsOf: a) }
            if let a = prefill.audio { loadAudio(a) }
        }
    }

    // MARK: 步骤指示

    private var header: some View {
        HStack(spacing: 0) {
            Text("导入角色").font(.system(size: 16, weight: .semibold))
            Spacer()
            ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                HStack(spacing: 6) {
                    ZStack {
                        Circle().fill(i < step ? Theme.success : i == step ? Theme.accent : Theme.fieldBG)
                        if i < step { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white) }
                        else { Text("\(i + 1)").font(.system(size: 10, weight: .bold)).foregroundStyle(i == step ? .white : Theme.text3) }
                    }
                    .frame(width: 20, height: 20)
                    Text(s).font(.system(size: 12, weight: i == step ? .semibold : .regular))
                        .foregroundStyle(i == step ? Theme.text : Theme.text2)
                }
                if i < steps.count - 1 { Rectangle().fill(Theme.divider).frame(width: 22, height: 1).padding(.horizontal, 6) }
            }
        }
        .padding(.horizontal, 24).frame(height: 56)
    }

    private var footer: some View {
        HStack {
            if let error { Label(error, systemImage: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(Theme.error) }
            Spacer()
            Button("取消") { app.player.stop(); dismiss() }.keyboardShortcut(.cancelAction)
            if step > 0 { Button("上一步") { error = nil; step -= 1 } }
            if step == 2 && avatar == nil { Button("跳过") { step = 3 } }
            if step < 3 {
                Button("下一步") { next() }.buttonStyle(.primary).disabled(!canNext).keyboardShortcut(.defaultAction)
            } else {
                Button { finish() } label: {
                    if working { ProgressView().controlSize(.small) } else { Text("完成") }
                }
                .buttonStyle(.primary).disabled(working || nameError != nil).keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, 24).frame(height: 60)
    }

    private var canNext: Bool {
        switch step {
        case 0: audio != nil && trimEnd - trimStart >= 1
        default: true
        }
    }

    private func next() {
        error = nil
        if step == 0, audio != nil {
            let len = trimEnd - trimStart
            if len > 15.5 { error = String(localized: "参考音频建议 5–15 秒，当前 \(String(format: "%.1f", len)) 秒（超过 15 秒的部分不会用于克隆）") }
        }
        if step == 1, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            error = L("参考文本为空：可以继续，但情绪样本将只能使用内置示例句")
        }
        step += 1
    }

    // MARK: 1 参考音频

    private var audioStep: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 12) {
                if let audio {
                    HStack {
                        PlayButton(playing: app.player.isPlaying(audio), size: 30) {
                            if app.player.isPlaying(audio) { app.player.stop() } else { app.player.play(audio, from: trimStart) }
                        }
                        Text(audio.lastPathComponent).font(.system(size: 13, weight: .medium)).lineLimit(1)
                        Spacer()
                        Button("更换…") { pickAudio() }.buttonStyle(.ghost)
                    }
                    TrimWaveformView(url: audio, duration: duration, start: $trimStart, end: $trimEnd, playhead: app.player.time(for: audio))
                        .frame(height: 90)
                    HStack {
                        Text("\(fmt(trimStart)) – \(fmt(trimEnd))").font(Theme.mono(12))
                        Spacer()
                        let len = trimEnd - trimStart
                        Text("已选 \(String(format: "%.1f", len)) 秒")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle((5...15).contains(len) ? Theme.success : Theme.warning)
                    }
                    .onChange(of: app.player.currentTime) { _, t in
                        if app.player.currentURL == audio, app.player.isPlaying, t >= trimEnd { app.player.stop() }
                    }
                } else {
                    dropZone(L("拖入音频文件，或点击选择"), sub: L("支持 wav / mp3 / m4a / flac，非 wav 会自动转换"), icon: "waveform.badge.plus") { pickAudio() }
                        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { p in DropUtil.urls(from: p) { if let u = $0.first { loadAudio(u) } } }
                }
            }
            tips([L("建议单人、无背景音乐"), L("语气平常，不要刻意表演"), L("拖动两侧手柄裁剪到 5–15 秒"), L("8–12 秒效果最佳")])
        }
    }

    // MARK: 2 参考文本

    private var textStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("参考音频里说的话（逐字一致）").font(.system(size: 13, weight: .medium))
                Spacer()
                Button("导入 .txt…") {
                    if let u = Panels.chooseFile(types: ["txt"], title: L("选择参考文本")), let s = try? String(contentsOf: u, encoding: .utf8) { text = s }
                }.buttonStyle(.ghost)
            }
            TextEditor(text: $text)
                .font(.system(size: 15))
                .scrollContentBackground(.hidden)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: Theme.rMedium).fill(Theme.fieldBG))
            HStack {
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Label("文本为空：可以继续，IndexTTS 2.5 不需要参考文本也能克隆", systemImage: "exclamationmark.triangle")
                        .font(Theme.caption).foregroundStyle(Theme.warning)
                }
                Spacer()
                Text("\(text.filter { !$0.isWhitespace }.count) 字").font(Theme.mono(11)).foregroundStyle(Theme.text3)
            }
        }
    }

    // MARK: 3 头像

    private var avatarStep: some View {
        HStack(spacing: 30) {
            ZStack {
                Circle().fill(Theme.avatarBG)
                if let avatar {
                    Image(nsImage: avatar).resizable().scaledToFill()
                } else {
                    Text(Voice.initials(name.isEmpty ? (audio?.deletingPathExtension().lastPathComponent ?? "?") : name))
                        .font(.system(size: 54, weight: .semibold)).foregroundStyle(Theme.avatarFG)
                }
            }
            .frame(width: 180, height: 180).clipShape(Circle())
            .overlay(Circle().strokeBorder(dropTargeted ? Theme.accent : Theme.cardBorder, lineWidth: 2))
            .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { p in DropUtil.urls(from: p) { if let u = $0.first { loadAvatar(u) } } }
            .onTapGesture { pickAvatar() }
            VStack(alignment: .leading, spacing: 10) {
                Text("拖入图片或点击选择").font(.system(size: 14, weight: .medium))
                Text("PNG / JPG / WebP，最大 5MB。会居中裁剪成圆形，保存为 512×512 的 avatar.png。跳过则使用首字占位头像。")
                    .font(.system(size: 12)).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("选择图片…") { pickAvatar() }.buttonStyle(.ghost)
                    if avatar != nil { Button("移除") { avatar = nil }.buttonStyle(.ghost) }
                }
            }
            .frame(width: 300)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: 4 基本信息

    private var nameError: String? {
        guard let root = app.paths.voicesURL else { return L("未设置角色库目录") }
        return VoiceImporter.validateName(name, in: root)
    }

    private var infoStep: some View {
        Form {
            TextField("名字", text: $name, prompt: Text(L("同时作为文件夹名")))
            if let e = nameError, !name.isEmpty { Text(e).font(Theme.caption).foregroundStyle(Theme.error) }
            Picker("语言", selection: $language) {
                Text("中文").tag("zh"); Text("English").tag("en"); Text("日本語").tag("ja"); Text("Español").tag("es"); Text("العربية").tag("ar")
            }
            Picker("性别", selection: $gender) {
                Text("未设置").tag(""); Text(L("女")).tag("female"); Text(L("男")).tag("male"); Text(L("其他")).tag("other")
            }
            LabeledContent("标签") { TokenField(tags: $tags) }
            Toggle("自动生成 8 种情绪样本", isOn: $autoGenerate)
            Text("完成后会在后台生成音色缓存和开心 / 悲伤 / 愤怒 / 害怕 / 厌恶 / 忧郁 / 惊讶 / 平静 8 个样本。你随时可以开始合成，样本生成会自动让出后端。")
                .font(Theme.caption).foregroundStyle(Theme.text3)
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    // MARK: 动作

    private func finish() {
        guard let root = app.paths.voicesURL else { return }
        if let replace = prefill.replaceVoice, let v = app.library.voice(named: replace), let audio {
            working = true
            Task {
                do {
                    try await VoiceImporter.replaceReference(v, audio: audio, trim: trimStart...trimEnd, text: text)
                    app.library.reload(v.name)
                    app.jobs.warmCache(v.name)
                    app.notify(.success, L("已替换参考音频"), v.name)
                    dismiss()
                } catch { self.error = error.localizedDescription }
                working = false
            }
            return
        }
        guard let audio else { error = L("请先选择参考音频"); step = 0; return }
        working = true
        var meta = VoiceMeta(displayName: name)
        meta.language = language; meta.gender = gender; meta.tags = tags
        let input = VoiceImporter.Input(name: name, audio: audio, trim: trimStart...trimEnd, text: text, avatar: avatar, meta: meta)
        Task {
            do {
                _ = try await VoiceImporter.create(input, in: root)
                let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
                app.library.reload(n)
                app.selectedVoiceName = n
                app.jobs.warmCache(n)
                if autoGenerate { app.jobs.enqueueSamples(voice: n) }
                app.notify(.success, String(localized: "已导入角色「\(n)」"), autoGenerate ? L("正在后台生成 8 种情绪样本") : "")
                app.player.stop()
                dismiss()
            } catch { self.error = error.localizedDescription }
            working = false
        }
    }

    private func pickAudio() {
        if let u = Panels.chooseFile(types: Panels.audioTypes, title: L("选择参考音频")) { loadAudio(u) }
    }

    private func loadAudio(_ u: URL) {
        audio = u
        duration = AudioTrimmer.duration(u)
        trimStart = 0
        trimEnd = min(duration, 15)
        if name.isEmpty {
            let base = u.deletingPathExtension().lastPathComponent
            name = base == "ref" ? u.deletingLastPathComponent().lastPathComponent : base
        }
        if text.isEmpty {
            let t = u.deletingPathExtension().appendingPathExtension("txt")
            text = (try? String(contentsOf: t, encoding: .utf8)) ?? ""
        }
    }

    private func pickAvatar() {
        if let u = Panels.chooseFile(types: Panels.imageTypes, title: L("选择头像")) { loadAvatar(u) }
    }

    private func loadAvatar(_ u: URL) {
        if let s = (try? FileManager.default.attributesOfItem(atPath: u.path))?[.size] as? Int, s > 5 * 1024 * 1024 {
            error = L("图片超过 5MB"); return
        }
        avatar = NSImage(contentsOf: u)
    }

    private func fmt(_ t: Double) -> String { String(format: "%d:%04.1f", Int(t) / 60, t.truncatingRemainder(dividingBy: 60)) }

    private func dropZone(_ title: String, sub: String, icon: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 30)).foregroundStyle(dropTargeted ? Theme.accent : Theme.text3)
            Text(title).font(.system(size: 14, weight: .medium))
            Text(sub).font(Theme.caption).foregroundStyle(Theme.text3)
        }
        .frame(maxWidth: .infinity).frame(height: 200)
        .background(RoundedRectangle(cornerRadius: Theme.rLarge).fill(dropTargeted ? Theme.accentLight : Theme.fieldBG))
        .overlay(RoundedRectangle(cornerRadius: Theme.rLarge).strokeBorder(dropTargeted ? Theme.accent : Theme.cardBorder, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
    }

    private func tips(_ items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("提示", systemImage: "lightbulb").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text2)
            ForEach(items, id: \.self) { t in
                HStack(alignment: .top, spacing: 6) {
                    Circle().fill(Theme.accent).frame(width: 4, height: 4).padding(.top, 6)
                    Text(t).font(.system(size: 12)).foregroundStyle(Theme.text2)
                }
            }
        }
        .padding(14).frame(width: 200, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.rMedium).fill(Theme.panelBG))
    }
}
