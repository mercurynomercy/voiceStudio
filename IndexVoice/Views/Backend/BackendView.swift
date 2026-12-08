import SwiftUI

struct BackendView: View {
    @Environment(AppState.self) private var app
    @State private var confirmClear = false
    @State private var showSetup = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("工具 / 后端").font(.system(size: 17, weight: .semibold))
                Spacer()
            }
            .frame(height: 56 - 24)

            HStack(alignment: .top, spacing: 16) {
                statusCard
                actionsCard
            }

            LogView()
        }
        .padding(24)
        .background(Theme.mainBG)
        .task { await app.backend.refreshVersions() }
        .sheet(isPresented: $showSetup) { SetupRunSheet().environment(app) }
        .alert("清除所有角色的音色缓存？", isPresented: $confirmClear) {
            Button("清除", role: .destructive) {
                for v in app.library.voices { SpeakerCache.clear(v); app.library.cacheStates[v.name] = SpeakerCacheState.none }
                app.library.rescan()
                app.notify(.success, L("已清除音色缓存"), L("下次使用时会自动重新生成"))
            }
            Button("取消", role: .cancel) {}
        }
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle().fill(color).frame(width: 10, height: 10)
                Text(app.backend.status.label).font(.system(size: 15, weight: .semibold))
                if case .error(let m) = app.backend.status { Text(m).font(Theme.caption).foregroundStyle(Theme.error).lineLimit(2) }
            }
            info(L("端口"), app.backend.status == .notInstalled ? "-" : "\(app.backend.port)")
            HStack {
                Text("权重目录").foregroundStyle(Theme.text2).frame(width: 80, alignment: .leading)
                ModelDirPicker()
            }
            info(L("模型大小"), modelSize)
            HStack {
                info(L("已加载"), app.backend.loadedModel ?? L("未加载（首次生成时加载）"))
                if app.backend.loadedModel != nil {
                    Button("卸载") { Task { await app.backend.unloadNow() } }.controlSize(.small)
                }
            }
            info(L("内存占用"), app.backend.memoryMB.map { String(format: "%.1f GB", Double($0) / 1024) } ?? "-")
            info("Python", app.backend.pythonVersion.isEmpty ? "-" : app.backend.pythonVersion)
            info("uv", app.backend.uvVersion.isEmpty ? "-" : app.backend.uvVersion)
            info(L("后端目录"), app.paths.backendURL?.path ?? "-")
        }
        .font(.system(size: 12))
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).card()
    }

    private var actionsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button("启动") { app.backend.start() }.disabled(app.backend.status == .ready || app.backend.status == .starting)
                Button("停止") { Task { await app.backend.stop() } }
                Button("重启") { Task { await app.backend.restart() } }
            }
            Button("重新运行安装…") { showSetup = true }
            Button("清除所有音色缓存…") { confirmClear = true }
            Button("打开后端目录") { app.openFolder(app.paths.backendURL) }
            Button("打开日志文件") { app.reveal(app.backend.logFileURL) }
        }
        .buttonStyle(.bordered)
        .padding(16).frame(width: 240, alignment: .leading).card()
    }

    private var modelSize: String {
        switch ModelDirValidator.validate(app.paths.modelURL) {
        case .valid(let s): ByteCountFormatter.string(fromByteCount: s, countStyle: .file)
        case let r: r.label
        }
    }

    private func info(_ k: String, _ v: String) -> some View {
        HStack(alignment: .top) {
            Text(k).foregroundStyle(Theme.text2).frame(width: 80, alignment: .leading)
            Text(v).textSelection(.enabled).lineLimit(2).truncationMode(.middle)
        }
    }

    private var color: Color {
        switch app.backend.status {
        case .ready: Theme.success
        case .starting: Theme.warning
        case .error: Theme.error
        default: Theme.text3
        }
    }
}

/// 当前权重目录下拉切换（切换后自动重启后端）
struct ModelDirPicker: View {
    @Environment(AppState.self) private var app
    var body: some View {
        Menu {
            ForEach(app.paths.config.modelDirs) { m in
                Button {
                    app.paths.config.currentModelID = m.id
                    app.modelOrBackendChanged()
                } label: {
                    if m.id == app.paths.currentModel?.id { Label(m.name + "  " + m.dir.path, systemImage: "checkmark") } else { Text(m.name + "  " + m.dir.path) }
                }
            }
            Divider()
            Button("添加权重目录…") {
                if let u = Panels.chooseDirectory(title: L("选择 IndexTTS 2.5 权重目录")) {
                    app.paths.addModelDir(u); app.modelOrBackendChanged()
                }
            }
        } label: {
            Text(app.paths.currentModel?.name ?? L("未设置")).lineLimit(1)
        }
        .fixedSize()
    }
}

/// 日志查看器：等宽字体，可过滤 ERROR，可复制
struct LogView: View {
    @Environment(AppState.self) private var app
    @State private var errorsOnly = false
    @State private var query = ""

    private var lines: [String] {
        app.backend.logLines.filter { l in
            (!errorsOnly || l.localizedCaseInsensitiveContains("error") || l.contains("Traceback") || l.contains("Exception"))
                && (query.isEmpty || l.localizedCaseInsensitiveContains(query))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SectionTitle(title: L("后端日志"), icon: "text.alignleft")
                Text("\(app.backend.logLines.count) 行").font(Theme.caption).foregroundStyle(Theme.text3)
                Spacer()
                SearchField(text: $query, placeholder: L("过滤")).frame(width: 200)
                Toggle("只看 ERROR", isOn: $errorsOnly).toggleStyle(.checkbox)
                Button("复制") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
                }.buttonStyle(.ghost)
                Button("清空") { app.backend.clearLog() }.buttonStyle(.ghost)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { i, l in
                            Text(l).font(Theme.mono(11))
                                .foregroundStyle(l.localizedCaseInsensitiveContains("error") ? Theme.error : l.hasPrefix("[IndexVoice]") ? Theme.accent : Theme.text)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(i)
                        }
                    }
                    .padding(10)
                }
                .background(RoundedRectangle(cornerRadius: Theme.rSmall).fill(Theme.fieldBG))
                .onChange(of: app.backend.logLines.count) { proxy.scrollTo(lines.count - 1, anchor: .bottom) }
            }
        }
    }
}

/// 重新运行安装（setup.sh），实时日志与进度
struct SetupRunSheet: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("运行后端安装").font(.system(size: 16, weight: .semibold))
            SetupProgressView()
            HStack {
                Spacer()
                if app.setup.running { Button("取消") { app.setup.cancel() } }
                Button(app.setup.running ? L("后台运行") : L("关闭")) { dismiss() }
                if !app.setup.running {
                    Button("开始") {
                        Task { await app.backend.stop() }
                        let empty = ModelDirValidator.validate(app.paths.modelURL) == .empty
                        app.setup.runSetup(paths: app.paths, downloadModel: empty)
                    }.buttonStyle(.primary)
                }
            }
        }
        .padding(24).frame(width: 640, height: 460)
        .onChange(of: app.setup.running) { _, r in
            if !r && app.setup.succeeded { app.backend.refreshInstalledState(); app.backend.start() }
        }
    }
}

struct SetupProgressView: View {
    @Environment(AppState.self) private var app
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(app.setup.stage.isEmpty ? L("等待开始") : app.setup.stage).font(.system(size: 12, weight: .medium))
                Spacer()
                Text("\(Int(app.setup.progress * 100))%").font(Theme.mono(11))
            }
            ProgressView(value: app.setup.progress).tint(app.setup.exitCode.map { $0 == 0 ? Theme.success : Theme.error } ?? Theme.accent)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(app.setup.log.enumerated()), id: \.offset) { i, l in
                            Text(l).font(Theme.mono(10)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).id(i)
                        }
                    }.padding(8)
                }
                .background(RoundedRectangle(cornerRadius: Theme.rSmall).fill(Theme.fieldBG))
                .onChange(of: app.setup.log.count) { proxy.scrollTo(app.setup.log.count - 1) }
            }
        }
    }
}
