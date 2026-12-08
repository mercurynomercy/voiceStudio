import SwiftUI

struct SettingsView: View {
    @Environment(AppState.self) private var app

    var body: some View {
        TabView {
            StorageSettings().tabItem { Label("存储位置", systemImage: "externaldrive") }
            SampleSettings().tabItem { Label("情绪样本", systemImage: "face.smiling") }
            GenerationSettings().tabItem { Label("生成", systemImage: "waveform") }
            BackendSettings().tabItem { Label("后端", systemImage: "cpu") }
        }
        .frame(width: 720, height: 600)
        .background(Theme.mainBG)
    }
}

private struct StorageSettings: View {
    @Environment(AppState.self) private var app
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(PathKind.allCases) { k in
                    PathRow(kind: k)
                    Divider()
                }
                HStack {
                    Text("HF 镜像地址").font(.system(size: 13, weight: .medium))
                    TextField("留空使用官方地址，例如 https://hf-mirror.com",
                              text: Binding(get: { app.paths.config.hfEndpoint }, set: { app.paths.config.hfEndpoint = $0 }))
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { app.modelOrBackendChanged() }
                }
                Text("配置保存在 ~/Library/Application Support/IndexVoice/config.json；其余数据只存放在上面选择的文件夹里。")
                    .font(Theme.caption).foregroundStyle(Theme.text3)
            }
            .padding(20)
        }
    }
}

private struct SampleSettings: View {
    @Environment(AppState.self) private var app
    @State private var editScripts = false
    var body: some View {
        let c = Binding(get: { app.paths.config }, set: { app.paths.config = $0 })
        Form {
            Picker("样本文本来源", selection: c.sampleTextSource) {
                Text("内置示例句（推荐）").tag(SampleTextSource.builtin)
                Text("使用 ref.txt").tag(SampleTextSource.refText)
            }
            LabeledContent("样本情绪强度") {
                HStack {
                    Slider(value: c.sampleAlpha, in: 0.1...1, step: 0.05)
                    Text(String(format: "%.2f", app.paths.config.sampleAlpha)).font(Theme.mono(11)).frame(width: 36)
                }
            }
            Toggle("导入角色时自动生成 8 种情绪样本", isOn: c.autoGenerateSamples)
            Button("编辑内置朗读稿和示例句…") { editScripts = true }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $editScripts) { ScriptsEditor().environment(app) }
    }
}

private struct GenerationSettings: View {
    @Environment(AppState.self) private var app
    @State private var uiLanguage = UILanguage.current
    @State private var askRestart = false
    var body: some View {
        let c = Binding(get: { app.paths.config }, set: { app.paths.config = $0 })
        Form {
            Picker("默认情绪驱动方式", selection: c.defaultDriveMode) {
                Text("样本音频").tag(EmotionDriveMode.sampleAudio)
                Text("情绪向量").tag(EmotionDriveMode.vector)
            }
            Toggle("生成后自动播放", isOn: c.autoplay)
            Picker("默认语言", selection: c.defaultLanguage) {
                ForEach(Composer.languages, id: \.0) { Text($0.1).tag($0.0) }
            }
            Picker("默认导出格式", selection: c.exportFormat) {
                Text("WAV").tag(ExportFormat.wav)
                Text("M4A").tag(ExportFormat.m4a)
                Text("MP3（需要 ffmpeg）").tag(ExportFormat.mp3).disabled(TakeStore.ffmpegURL == nil)
            }
            LabeledContent("外观") { Text(L("浅色（固定）")).foregroundStyle(Theme.text2) }
            Picker("界面语言", selection: $uiLanguage) {
                ForEach(UILanguage.allCases) { Text(verbatim: $0.title).tag($0) }
            }
            .onChange(of: uiLanguage) { _, new in
                UILanguage.apply(new)
                askRestart = true
            }
        }
        .formStyle(.grouped)
        .alert("切换界面语言后需要重启 IndexVoice 才能生效。", isPresented: $askRestart) {
            Button("立即重启") { UILanguage.relaunch() }
            Button("稍后", role: .cancel) {}
        }
    }
}

private struct BackendSettings: View {
    @Environment(AppState.self) private var app
    var body: some View {
        let c = Binding(get: { app.paths.config }, set: { app.paths.config = $0 })
        Form {
            Toggle("启动 App 时自动启动后端", isOn: c.autoStartBackend)
            Picker("空闲后卸载模型（省内存）", selection: c.idleUnloadMinutes) {
                Text("从不").tag(0)
                Text(L("2 分钟")).tag(2); Text("5 分钟").tag(5); Text(L("10 分钟")).tag(10)
                Text(L("15 分钟")).tag(15); Text(L("30 分钟")).tag(30); Text(L("60 分钟")).tag(60)
            }
            Text("模型加载后会占用 20 GB 以上内存。每次生成结束都会清理缓存；空闲到时在后端进程内卸载模型（降到约 0.6 GB），下次生成自动重新加载，只多几秒。正在生成时不会卸载。")
                .font(Theme.caption).foregroundStyle(Theme.text3)
        }
        .formStyle(.grouped)
        .onChange(of: app.paths.config.idleUnloadMinutes) { app.backend.applyIdleSetting() }
    }
}

/// 编辑 Scripts.json（朗读稿 / 录音提示 / 情绪示例句）
struct ScriptsEditor: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var data = ScriptsData(referenceScripts: [:], recordingTips: [], emotionSentences: [:])
    @State private var zhScripts = ""
    @State private var enScripts = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("内置朗读稿与示例句").font(.system(size: 16, weight: .semibold))
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("8 种情绪样本句").font(.system(size: 13, weight: .semibold))
                    Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                        ForEach(Emotion.allCases) { e in
                            GridRow {
                                EmotionTag(label: e.name, emotion: e)
                                TextField("中文", text: binding(e, \.zh)).textFieldStyle(.roundedBorder)
                                TextField("English", text: binding(e, \.en)).textFieldStyle(.roundedBorder)
                            }
                        }
                    }
                    Text("参考音频朗读稿 · 中文（每行一段）").font(.system(size: 13, weight: .semibold))
                    TextEditor(text: $zhScripts).font(.system(size: 12)).frame(height: 110).border(Theme.cardBorder)
                    Text("参考音频朗读稿 · English（每行一段）").font(.system(size: 13, weight: .semibold))
                    TextEditor(text: $enScripts).font(.system(size: 12)).frame(height: 110).border(Theme.cardBorder)
                }
            }
            HStack {
                Button("恢复默认") { app.scripts.resetToDefault(); load() }
                Spacer()
                Button("取消") { dismiss() }
                Button("保存") {
                    data.referenceScripts["zh"] = zhScripts.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
                    data.referenceScripts["en"] = enScripts.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
                    app.scripts.update(data); dismiss()
                }.buttonStyle(.primary)
            }
        }
        .padding(20).frame(width: 760, height: 620)
        .onAppear(perform: load)
    }

    private func load() {
        data = app.scripts.data
        zhScripts = (data.referenceScripts["zh"] ?? []).joined(separator: "\n")
        enScripts = (data.referenceScripts["en"] ?? []).joined(separator: "\n")
    }

    private func binding(_ e: Emotion, _ kp: WritableKeyPath<ScriptsData.Pair, String>) -> Binding<String> {
        Binding(get: { data.emotionSentences[e.rawValue]?[keyPath: kp] ?? "" },
                set: { v in
                    var p = data.emotionSentences[e.rawValue] ?? .init(zh: "", en: "")
                    p[keyPath: kp] = v
                    data.emotionSentences[e.rawValue] = p
                })
    }
}
