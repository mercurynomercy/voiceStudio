import SwiftUI

struct VoiceSamplePanel: View {
    @Environment(AppState.self) private var app
    @State private var showNotifications = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "waveform").foregroundStyle(Theme.text2)
                Text("音色样本").font(Theme.title)
                Spacer()
                ZStack(alignment: .topTrailing) {
                    IconButton(icon: "bell", active: showNotifications, help: L("通知")) {
                        showNotifications.toggle(); app.unreadCount = 0
                    }
                    if app.unreadCount > 0 {
                        Text("\(min(app.unreadCount, 99))").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                            .padding(.horizontal, 4).frame(minWidth: 14, minHeight: 14)
                            .background(Capsule().fill(Theme.error)).offset(x: 4, y: -2)
                    }
                }
                .popover(isPresented: $showNotifications, arrowEdge: .bottom) { NotificationList() }
                IconButton(icon: "chevron.right", help: L("收起  ⌘⌥\\")) { app.showInspector = false }
            }
            .padding(.horizontal, 14).frame(height: 56)

            if let v = app.selectedVoice {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        VoiceHeader(voice: v)
                        ReferencePlayerCard(voice: v)
                        Button { app.editVoice = v } label: {
                            Label("编辑声音", systemImage: "pencil").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.ghost)
                        .background(RoundedRectangle(cornerRadius: Theme.rSmall).strokeBorder(Theme.cardBorder))
                        EmotionSampleGrid(voice: v)
                        OptionalInfoSection(voice: v)
                    }
                    .padding(.horizontal, 14).padding(.bottom, 20)
                }
            } else {
                Spacer()
                Text("选择一个角色").foregroundStyle(Theme.text3)
                Spacer()
            }
        }
        .background(Theme.panelBG)
    }
}

struct VoiceHeader: View {
    @Environment(AppState.self) private var app
    let voice: Voice
    @State private var dropTargeted = false
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 14) {
            AvatarView(voice: voice, size: 72)
                .overlay {
                    if hovering || dropTargeted {
                        Circle().fill(.black.opacity(0.35))
                            .overlay(Image(systemName: "camera.fill").foregroundStyle(.white))
                    }
                }
                .onHover { hovering = $0 }
                .onTapGesture { pick() }
                .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { p in DropUtil.urls(from: p) { if let u = $0.first { setAvatar(u) } } }
                .help("点击或拖入图片更换头像")
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(voice.displayName).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                    if app.library.cacheStates[voice.name] == .ready {
                        Image(systemName: "touchid").foregroundStyle(Theme.accent).help("音色已缓存")
                    }
                }
                Text("点击或拖入图片，支持 PNG / JPG / WebP，最大 5MB")
                    .font(Theme.caption).foregroundStyle(Theme.text3).fixedSize(horizontal: false, vertical: true)
                Button { pick() } label: { Label("搜索图片", systemImage: "magnifyingglass") }
                    .buttonStyle(.ghost).padding(.leading, -8)
                    .help("从本地选择图片（不联网）")
            }
        }
    }

    private func pick() {
        let p = NSOpenPanel()
        p.allowedContentTypes = Panels.imageTypes.compactMap { .init(filenameExtension: $0) }
        p.directoryURL = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
        p.message = L("选择头像图片")
        if p.runModal() == .OK, let u = p.url { setAvatar(u) }
    }

    private func setAvatar(_ u: URL) {
        do {
            try AvatarWriter.write(u, to: voice.url)
            app.library.reload(voice.name)
        } catch { app.notify(.error, L("头像设置失败"), error.localizedDescription) }
    }
}

/// 参考音频播放器卡片
struct ReferencePlayerCard: View {
    @Environment(AppState.self) private var app
    let voice: Voice
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if voice.hasRef {
                let url = voice.refURL
                HStack(spacing: 10) {
                    PlayButton(playing: app.player.isPlaying(url), size: 34) { app.player.toggle(url) }
                    WaveformView(url: url, bars: 120, height: 34, progress: app.player.fraction(for: url)) { f in
                        app.player.seek(url, fraction: f)
                    }
                }
                HStack {
                    Text("参考音频").font(Theme.caption).foregroundStyle(Theme.text3)
                    Spacer()
                    Text("\(AudioPlayer.formatTime(app.player.time(for: url))) / \(AudioPlayer.formatTime(AudioTrimmer.duration(url)))")
                        .font(Theme.mono(11)).foregroundStyle(Theme.text2)
                }
            } else {
                Label("缺少参考音频 ref.wav", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12)).foregroundStyle(Theme.warning)
            }
            if !voice.refText.isEmpty {
                Text(voice.refText)
                    .font(.system(size: 12)).foregroundStyle(Theme.text2)
                    .lineLimit(expanded ? nil : 4)
                    .textSelection(.enabled)
                if voice.refText.count > 80 {
                    Button(expanded ? L("收起") : L("展开")) { expanded.toggle() }
                        .buttonStyle(.plain).font(Theme.caption).foregroundStyle(Theme.accent)
                }
            }
        }
        .padding(12)
        .card()
    }
}

/// 情绪样本 2 列 × 4 行
struct EmotionSampleGrid: View {
    @Environment(AppState.self) private var app
    let voice: Voice
    @State private var alphaEdit: Emotion?
    @State private var alphaValue = 0.7

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionTitle(title: L("情绪样本"))
                if refChanged {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Theme.warning)
                        .help("参考音频已改变，建议重新生成情绪样本")
                }
                Spacer()
                if let (d, t) = app.jobs.sampleProgress(voice: voice.name) {
                    ProgressRing(done: d, total: t)
                    Button("停止") { app.jobs.cancelSamples(voice: voice.name) }.buttonStyle(.ghost)
                } else if voice.hasAnySamples {
                    Button { app.generateSamples(for: voice) } label: { Label("全部重新生成", systemImage: "arrow.clockwise") }
                        .buttonStyle(.ghost).disabled(!voice.hasRef)
                }
            }
            if !voice.hasAnySamples && app.jobs.sampleProgress(voice: voice.name) == nil {
                VStack(spacing: 10) {
                    Image(systemName: "face.smiling").font(.system(size: 24)).foregroundStyle(Theme.text3)
                    Text("还没有情绪样本").font(Theme.body).foregroundStyle(Theme.text2)
                    Button { app.generateSamples(for: voice) } label: { Label("生成 8 种情绪样本", systemImage: "sparkles") }
                        .buttonStyle(.primary).disabled(!voice.hasRef)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 18)
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(Emotion.allCases) { e in cell(e) }
                }
            }
        }
        .padding(12)
        .card()
        .popover(item: $alphaEdit) { e in
            VStack(alignment: .leading, spacing: 10) {
                Text("调整「\(e.name)」样本强度").font(.system(size: 13, weight: .semibold))
                HStack {
                    Slider(value: $alphaValue, in: 0.1...1).controlSize(.small)
                    Text(String(format: "%.2f", alphaValue)).font(Theme.mono(11))
                }
                HStack { Spacer(); Button("重新生成") { app.jobs.enqueueSamples(voice: voice.name, emotions: [e], alpha: alphaValue, overwriteUser: true); alphaEdit = nil }.buttonStyle(.primary) }
            }
            .padding(14).frame(width: 260)
        }
    }

    private var refChanged: Bool {
        guard let m = voice.manifest, !m.sourceRefHash.isEmpty, let h = SpeakerCache.currentHash(of: voice) else { return false }
        return m.sourceRefHash != h
    }

    private func cell(_ e: Emotion) -> some View {
        let url = voice.sampleURL(e)
        let item = voice.manifest?[e]
        let running = app.jobs.isRunning(voice: voice.name, emotion: e)
        let pending = app.jobs.isPending(voice: voice.name, emotion: e)
        return HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 3).fill(e.solidColor).frame(width: 4, height: 26)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 3) {
                    Text(e.name).font(.system(size: 12, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.75)
                    if item?.isUser == true { Circle().fill(Theme.accent).frame(width: 5, height: 5).help("用户替换") }
                }
                Text(url.map { String(format: "%.1fs", AudioTrimmer.duration($0)) } ?? (pending ? L("排队中") : L("未生成")))
                    .font(Theme.mono(10)).foregroundStyle(Theme.text3)
            }
            Spacer(minLength: 0)
            if running || (pending && url == nil) {
                ProgressView().controlSize(.small).scaleEffect(0.7)
            } else if let url {
                Button { app.player.toggle(url) } label: {
                    Image(systemName: app.player.isPlaying(url) ? "stop.fill" : "play.fill").font(.system(size: 10))
                        .foregroundStyle(e.solidColor).frame(width: 22, height: 22).background(Circle().fill(e.lightColor))
                }.buttonStyle(.plain)
            }
            Menu {
                Button("↺ 重新生成（换 seed）") { app.jobs.enqueueSamples(voice: voice.name, emotions: [e], overwriteUser: true) }
                Button("调整强度后重生成…") { alphaValue = item?.alpha ?? app.paths.config.sampleAlpha; alphaEdit = e }
                Button("用自己的录音 / 文件替换…") { replace(e) }
                Button("恢复为自动生成") { app.jobs.enqueueSamples(voice: voice.name, emotions: [e], overwriteUser: true) }
                    .disabled(item?.isUser != true)
                Divider()
                Button("在 Finder 中显示") { app.reveal(url ?? EmotionSamples.dir(voice.url)) }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 11)).foregroundStyle(Theme.text2).frame(width: 18, height: 22)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: Theme.rSmall).fill(e.lightColor.opacity(0.45)))
        .help(item?.text ?? "")
    }

    private func replace(_ e: Emotion) {
        guard let u = Panels.chooseFile(types: Panels.audioTypes, title: String(localized: "选择替换「\(e.name)」的音频")) else { return }
        let txtURL = u.deletingPathExtension().appendingPathExtension("txt")
        let text = (try? String(contentsOf: txtURL, encoding: .utf8)) ?? voice.manifest?[e]?.text ?? ""
        do {
            try EmotionSamples.replaceWithUserFile(voice.url, e, file: u, text: text)
            WaveformCache.shared.invalidate(EmotionSamples.wavURL(voice.url, e))
            app.library.reload(voice.name)
            app.notify(.success, String(localized: "已替换「\(e.name)」样本"), L("标记为用户样本，自动重新生成时不会覆盖"))
        } catch { app.notify(.error, L("替换失败"), error.localizedDescription) }
    }
}

/// 可选信息折叠区
struct OptionalInfoSection: View {
    @Environment(AppState.self) private var app
    let voice: Voice
    @State private var expanded = false
    @State private var meta = VoiceMeta(displayName: "")
    @State private var tagText = ""

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 10) {
                labeled(L("语言")) {
                    Picker("", selection: $meta.language) {
                        Text("中文").tag("zh"); Text("English").tag("en"); Text("日本語").tag("ja")
                        Text("Español").tag("es"); Text("العربية").tag("ar")
                    }.labelsHidden()
                }
                labeled(L("性别")) {
                    Picker("", selection: $meta.gender) {
                        Text("未设置").tag(""); Text(L("女")).tag("female"); Text(L("男")).tag("male"); Text(L("其他")).tag("other")
                    }.labelsHidden()
                }
                labeled(L("标签")) { TokenField(tags: $meta.tags) }
                labeled(L("备注")) {
                    TextField("", text: $meta.notes, axis: .vertical).lineLimit(2...5).textFieldStyle(.roundedBorder)
                }
                labeled(L("默认情绪")) {
                    Text(meta.defaultEmotion.map { String(localized: "\($0.spec.shortLabel) · 强度 \(String(format: "%.2f", $0.alpha))") } ?? L("标准"))
                        .font(.system(size: 12)).foregroundStyle(Theme.text2)
                }
            }
            .padding(.top, 8)
        } label: {
            SectionTitle(title: L("可选信息"))
        }
        .padding(12)
        .card()
        .onAppear { meta = voice.meta }
        .onChange(of: voice.meta) { _, m in if m != meta { meta = m } }
        .onChange(of: meta) { _, m in
            guard m != voice.meta, var v = app.library.voice(named: voice.name) else { return }
            v.meta = m
            try? app.library.update(v)
        }
    }

    private func labeled<C: View>(_ t: String, @ViewBuilder _ c: () -> C) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(t).font(.system(size: 12)).foregroundStyle(Theme.text2).frame(width: 56, alignment: .leading)
            c()
        }
    }
}

/// 简易 Token 输入（回车添加，点 × 删除）
struct TokenField: View {
    @Binding var tags: [String]
    @State private var input = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !tags.isEmpty {
                FlowLayout(spacing: 4) {
                    ForEach(tags, id: \.self) { t in
                        HStack(spacing: 3) {
                            Text(t).font(.system(size: 11))
                            Button { tags.removeAll { $0 == t } } label: { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)) }
                                .buttonStyle(.plain)
                        }
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Capsule().fill(Theme.accentLight))
                    }
                }
            }
            TextField("输入后回车添加", text: $input).textFieldStyle(.roundedBorder)
                .onSubmit {
                    let t = input.trimmingCharacters(in: .whitespaces)
                    if !t.isEmpty && !tags.contains(t) { tags.append(t) }
                    input = ""
                }
        }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 300
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x + sz.width > w, x > 0 { x = 0; y += rowH + spacing; rowH = 0 }
            x += sz.width + spacing; rowH = max(rowH, sz.height)
        }
        return CGSize(width: w, height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x + sz.width > bounds.maxX, x > bounds.minX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: .unspecified)
            x += sz.width + spacing; rowH = max(rowH, sz.height)
        }
    }
}

struct NotificationList: View {
    @Environment(AppState.self) private var app
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("通知").font(.system(size: 13, weight: .semibold))
                Spacer()
                Button("清空") { app.notifications.removeAll() }.buttonStyle(.ghost)
            }
            .padding(10)
            Divider()
            if app.notifications.isEmpty {
                Text("没有通知").foregroundStyle(Theme.text3).frame(maxWidth: .infinity).padding(30)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(app.notifications) { n in
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: n.kind.icon).foregroundStyle(n.kind.color)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(n.title).font(.system(size: 12, weight: .medium))
                                    if !n.detail.isEmpty { Text(n.detail).font(Theme.caption).foregroundStyle(Theme.text2).lineLimit(3) }
                                    Text(n.date.formatted(date: .omitted, time: .shortened)).font(Theme.caption).foregroundStyle(Theme.text3)
                                }
                            }
                            .padding(10)
                            Divider()
                        }
                    }
                }
                .frame(maxHeight: 360)
            }
        }
        .frame(width: 320)
    }
}
