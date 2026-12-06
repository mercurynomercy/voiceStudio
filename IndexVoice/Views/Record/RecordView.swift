import AVFoundation
import SwiftUI

/// 录制新声音：设备 → 语言 → 朗读稿 → 倒数录音 → 电平/波形 → 裁剪/回放 → 保存为新角色 / 替换参考音频
struct RecordView: View {
    @Environment(AppState.self) private var app
    @State private var recorder = Recorder()
    @State private var language = "zh"
    @State private var script = ""
    @State private var recorded: URL?
    @State private var duration = 0.0
    @State private var trimStart = 0.0
    @State private var trimEnd = 0.0
    @State private var replaceTarget: String?

    private var recordingURL: URL { PathsStore.appSupport.appendingPathComponent("recording.wav") }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("录制新声音").font(.system(size: 17, weight: .semibold))
                    Spacer()
                    Picker("输入设备", selection: $recorder.selectedDevice) {
                        ForEach(recorder.devices) { d in Text(d.name).tag(Optional(d.id)) }
                    }.frame(width: 260)
                    Picker("", selection: $language) { Text("中文").tag("zh"); Text("English").tag("en") }
                        .pickerStyle(.segmented).frame(width: 140)
                }
                .frame(height: 32)

                // 朗读稿（大字）
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("请用平时说话的语气朗读").font(Theme.caption).foregroundStyle(Theme.text3)
                        Spacer()
                        Button { script = app.scripts.randomReferenceScript(language: language, excluding: script) } label: {
                            Label("换一段", systemImage: "arrow.triangle.2.circlepath")
                        }.buttonStyle(.ghost).disabled(recorder.state == .recording)
                    }
                    TextEditor(text: $script)
                        .font(.system(size: 24, weight: .medium))
                        .lineSpacing(8)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 140)
                    if recorded != nil {
                        Label("录完后朗读稿会作为 ref.txt，请确认和实际读的一致", systemImage: "exclamationmark.circle")
                            .font(Theme.caption).foregroundStyle(Theme.warning)
                    }
                }
                .padding(20).card(radius: Theme.rLarge)

                // 录音控制
                VStack(spacing: 14) {
                    if recorder.state == .recording || recorder.state != .finished && recorded == nil {
                        LevelMeter(db: recorder.levelDB, peak: recorder.peakDB, clipped: recorder.clipped)
                        LiveWave(peaks: recorder.livePeaks).frame(height: 60)
                    } else if let recorded {
                        TrimWaveformView(url: recorded, duration: duration, start: $trimStart, end: $trimEnd, playhead: app.player.time(for: recorded))
                            .frame(height: 80)
                        HStack {
                            PlayButton(playing: app.player.isPlaying(recorded), size: 28) {
                                if app.player.isPlaying(recorded) { app.player.stop() } else { app.player.play(recorded, from: trimStart) }
                            }
                            Text(String(format: L("已选 %.1f 秒"), trimEnd - trimStart)).font(.system(size: 12, weight: .semibold))
                                .foregroundStyle((5...15).contains(trimEnd - trimStart) ? Theme.success : Theme.warning)
                            if recorder.clipped { Label("检测到爆音，建议降低音量重录", systemImage: "exclamationmark.triangle.fill").font(Theme.caption).foregroundStyle(Theme.error) }
                            Spacer()
                        }
                    }
                    HStack(spacing: 16) {
                        recordButton
                        if recorder.state == .recording {
                            Text(AudioPlayer.formatTime(recorder.elapsed)).font(Theme.mono(18))
                        }
                        Spacer()
                        if recorded != nil && recorder.state != .recording {
                            Button("重录") { recorded = nil; recorder.cancel() }.buttonStyle(.ghost)
                            Menu("替换某角色的参考音频") {
                                ForEach(app.library.sortedVoices) { v in Button(v.displayName) { replaceTarget = v.name } }
                            }.fixedSize()
                            Button("保存为新角色") { saveAsNew() }.buttonStyle(.primary)
                        }
                    }
                }
                .padding(20).card(radius: Theme.rLarge)
                if recorder.permissionDenied {
                    Label("没有麦克风权限。请在 系统设置 › 隐私与安全性 › 麦克风 中允许 IndexVoice。", systemImage: "mic.slash")
                        .font(Theme.caption).foregroundStyle(Theme.error)
                }
                if let err = recorder.errorMessage {
                    Label(err, systemImage: "exclamationmark.triangle")
                        .font(Theme.caption).foregroundStyle(Theme.error)
                }
                Spacer()
            }
            .padding(24)

            Divider()
            tips.frame(width: 300)
        }
        .background(Theme.mainBG)
        .onAppear { if script.isEmpty { script = app.scripts.randomReferenceScript(language: language) }; recorder.refreshDevices() }
        .onChange(of: language) { script = app.scripts.randomReferenceScript(language: language) }
        .onDisappear { recorder.cancel() }
        .alert("替换参考音频？", isPresented: Binding(get: { replaceTarget != nil }, set: { if !$0 { replaceTarget = nil } })) {
            Button("替换", role: .destructive) { replace() }
            Button("取消", role: .cancel) {}
        } message: { Text("将覆盖「\(replaceTarget ?? "")」的 ref.wav 和 ref.txt，并重新生成音色缓存。") }
    }

    private var recordButton: some View {
        Button {
            switch recorder.state {
            case .recording:
                if let u = try? recorder.stop(to: recordingURL) {
                    WaveformCache.shared.invalidate(u)
                    recorded = u
                    duration = AudioTrimmer.duration(u)
                    trimStart = 0; trimEnd = min(duration, 15)
                }
            case .countdown: recorder.cancel()
            default:
                recorded = nil
                app.player.stop()
                recorder.startWithCountdown()
            }
        } label: {
            ZStack {
                Circle().fill(recorder.state == .recording ? Theme.error : Theme.accent).frame(width: 64, height: 64)
                if case .countdown(let n) = recorder.state {
                    Text("\(n)").font(.system(size: 28, weight: .bold)).foregroundStyle(.white)
                } else if recorder.state == .recording {
                    RoundedRectangle(cornerRadius: 4).fill(.white).frame(width: 22, height: 22)
                } else {
                    Image(systemName: "mic.fill").font(.system(size: 24)).foregroundStyle(.white)
                }
            }
        }
        .buttonStyle(.plain)
        .help(recorder.state == .recording ? L("停止") : L("开始录音（倒数 3 秒）"))
    }

    private var tips: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("录音提示", systemImage: "lightbulb").font(.system(size: 13, weight: .semibold))
            ForEach(app.scripts.data.recordingTips, id: \.self) { t in
                HStack(alignment: .top, spacing: 8) {
                    Circle().fill(Theme.accent).frame(width: 5, height: 5).padding(.top, 6)
                    Text(t).font(.system(size: 12)).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
        }
        .padding(20)
        .background(Theme.panelBG)
    }

    /// 先按裁剪区间写出最终文件
    private func finalFile() throws -> URL? {
        guard let recorded else { return nil }
        let out = PathsStore.appSupport.appendingPathComponent("recording_trimmed.wav")
        try AudioTrimmer.convertToWav(recorded, to: out, range: trimStart...trimEnd, rate: 48000)
        return out
    }

    private func saveAsNew() {
        guard let f = try? finalFile() else { return }
        // 直接进入导入向导第 3 步（头像）
        app.importPrefill = ImportPrefill(audio: f, text: script, name: "", startStep: 2)
    }

    private func replace() {
        guard let name = replaceTarget, let v = app.library.voice(named: name), let f = try? finalFile() else { return }
        Task {
            do {
                try await VoiceImporter.replaceReference(v, audio: f, trim: nil, text: script)
                app.library.reload(name)
                app.jobs.warmCache(name)
                app.notify(.success, String(localized: "已替换「\(name)」的参考音频"), L("建议重新生成情绪样本"))
            } catch { app.notify(.error, L("替换失败"), error.localizedDescription) }
        }
    }
}

/// 电平表：-60…0 dB，-6 dB 处参考线，爆音变红
struct LevelMeter: View {
    var db: Float
    var peak: Float
    var clipped: Bool
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let f: (Float) -> CGFloat = { CGFloat(max(0, min(1, ($0 + 60) / 60))) * w }
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4).fill(Theme.fieldBG)
                RoundedRectangle(cornerRadius: 4)
                    .fill(clipped ? Theme.error : db > -6 ? Theme.warning : Theme.success)
                    .frame(width: f(db))
                Rectangle().fill(Theme.text2).frame(width: 2).offset(x: f(peak) - 1)
                Rectangle().fill(Theme.error.opacity(0.7)).frame(width: 1).offset(x: f(-6))
                Text("-6 dB").font(.system(size: 9)).foregroundStyle(Theme.text3).offset(x: f(-6) + 3, y: -14)
            }
        }
        .frame(height: 12)
        .padding(.top, 12)
    }
}

struct LiveWave: View {
    var peaks: [Float]
    var body: some View {
        Canvas { ctx, size in
            let n = 150
            let data = Array(peaks.suffix(n))
            let w = size.width / CGFloat(n)
            for (i, v) in data.enumerated() {
                let h = max(2, CGFloat(v) * size.height)
                let x = CGFloat(n - data.count + i) * w
                ctx.fill(Path(roundedRect: CGRect(x: x, y: (size.height - h) / 2, width: max(1, w - 1.5), height: h), cornerRadius: 1), with: .color(Theme.accent))
            }
        }
    }
}
