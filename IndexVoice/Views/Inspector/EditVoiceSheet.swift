import SwiftUI

/// 编辑声音：改名 / 替换参考音频（拖入或录制）/ 裁剪 / 编辑参考文本
struct EditVoiceSheet: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    let voice: Voice

    @State private var name = ""
    @State private var text = ""
    @State private var audio: URL?
    @State private var duration = 0.0
    @State private var trimStart = 0.0
    @State private var trimEnd = 0.0
    @State private var audioChanged = false
    @State private var saving = false
    @State private var error: String?
    @State private var askRegenerate: Voice?
    @State private var dropTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                AvatarView(voice: voice, size: 36)
                Text("编辑声音").font(.system(size: 16, weight: .semibold))
                Spacer()
            }

            labeled(L("名字")) {
                TextField("", text: $name).textFieldStyle(.roundedBorder)
                Text("会同步重命名文件夹").font(Theme.caption).foregroundStyle(Theme.text3)
            }

            labeled(L("参考音频")) {
                VStack(alignment: .leading, spacing: 8) {
                    if let audio {
                        HStack {
                            PlayButton(playing: app.player.isPlaying(audio), size: 26) {
                                if app.player.isPlaying(audio) { app.player.stop() } else { app.player.play(audio, from: trimStart) }
                            }
                            Text(audioChanged ? audio.lastPathComponent : "ref.wav").font(.system(size: 12, weight: .medium))
                            Spacer()
                            let len = trimEnd - trimStart
                            Text(String(format: L("%.1f 秒"), len)).font(.system(size: 12, weight: .semibold))
                                .foregroundStyle((5...15).contains(len) ? Theme.success : Theme.warning)
                        }
                        TrimWaveformView(url: audio, duration: duration, start: $trimStart, end: $trimEnd, playhead: app.player.time(for: audio))
                            .frame(height: 72)
                            .onChange(of: trimStart) { audioChanged = audioChanged || trimStart > 0.05 }
                            .onChange(of: trimEnd) { audioChanged = audioChanged || trimEnd < duration - 0.05 }
                    }
                    HStack {
                        Text("建议 5–15 秒、单人、无背景音乐").font(Theme.caption).foregroundStyle(Theme.text3)
                        Spacer()
                        Button("替换文件…") { if let u = Panels.chooseFile(types: Panels.audioTypes, title: L("替换参考音频")) { load(u, changed: true) } }
                            .buttonStyle(.ghost)
                        Button("去录制") {
                            dismiss()
                            app.tab = .record
                        }.buttonStyle(.ghost)
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: Theme.rMedium).fill(dropTargeted ? Theme.accentLight : Theme.fieldBG))
                .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { p in DropUtil.urls(from: p) { if let u = $0.first { load(u, changed: true) } } }
            }

            labeled(L("参考文本")) {
                TextEditor(text: $text).font(.system(size: 13)).frame(height: 90)
                    .scrollContentBackground(.hidden).padding(6)
                    .background(RoundedRectangle(cornerRadius: Theme.rSmall).fill(Theme.fieldBG))
            }

            HStack {
                if let error { Text(error).font(Theme.caption).foregroundStyle(Theme.error) }
                Spacer()
                Button("取消") { app.player.stop(); dismiss() }.keyboardShortcut(.cancelAction)
                Button { save() } label: { if saving { ProgressView().controlSize(.small) } else { Text("保存") } }
                    .buttonStyle(.primary).disabled(saving).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 620)
        .background(Theme.mainBG)
        .onAppear {
            name = voice.name
            text = voice.refText
            if voice.hasRef { load(voice.refURL, changed: false) }
        }
        .alert("参考音频已改变，是否重新生成 8 种情绪样本？", isPresented: Binding(get: { askRegenerate != nil }, set: { if !$0 { askRegenerate = nil; dismiss() } }), presenting: askRegenerate) { v in
            Button("重新生成") { app.generateSamples(for: v, onlyGenerated: true); dismiss() }
            Button("暂不", role: .cancel) { dismiss() }
        } message: { _ in Text("只重做自动生成的样本，你手动替换过的样本不会被覆盖。") }
    }

    private func labeled<C: View>(_ t: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(t).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text2)
            c()
        }
    }

    private func load(_ u: URL, changed: Bool) {
        audio = u
        duration = AudioTrimmer.duration(u)
        trimStart = 0
        trimEnd = changed ? min(duration, 15) : duration
        audioChanged = changed
    }

    private func save() {
        saving = true; error = nil
        app.player.stop()
        Task {
            do {
                var v = voice
                if name != voice.name { v = try app.library.rename(voice, to: name) }
                if app.selectedVoiceName == voice.name { app.selectedVoiceName = v.name }
                var refChanged = false
                if audioChanged, let audio {
                    // 从 ref.wav 自身裁剪时先复制一份，避免读写同一个文件
                    var src = audio
                    if audio.standardizedFileURL == voice.refURL.standardizedFileURL || audio.lastPathComponent == "ref.wav" && audio.deletingLastPathComponent() == voice.url {
                        src = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
                        try FileManager.default.copyItem(at: v.refURL, to: src)
                    }
                    try await VoiceImporter.replaceReference(v, audio: src, trim: trimStart...trimEnd, text: nil)
                    refChanged = true
                }
                if text != voice.refText {
                    try text.write(to: v.refTxtURL, atomically: true, encoding: .utf8)
                }
                app.library.reload(v.name)
                if refChanged {
                    app.jobs.warmCache(v.name)   // 保存后自动重新生成 speaker 缓存
                    if v.hasAnySamples || v.manifest != nil { askRegenerate = app.library.voice(named: v.name); saving = false; return }
                }
                dismiss()
            } catch { self.error = error.localizedDescription }
            saving = false
        }
    }
}
