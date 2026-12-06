import SwiftUI

/// 存储位置一行：路径 + [选择…] + 可用空间 + 在 Finder 中显示 + 校验 + Git 警告
struct PathRow: View {
    @Environment(AppState.self) private var app
    let kind: PathKind
    /// 向导模式下修改不触发后端重启/移动角色
    var wizard = false
    @State private var askMove: URL?
    @State private var gitTick = 0

    var body: some View {
        let url = app.paths.url(for: kind)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(kind.title).font(.system(size: 13, weight: .medium))
                    Text(kind.hint).font(Theme.caption).foregroundStyle(Theme.text3)
                }
                Spacer()
                Text(PathsStore.freeSpace(at: url)).font(Theme.caption).foregroundStyle(Theme.text3)
            }
            HStack(spacing: 6) {
                Text(url?.path.replacingOccurrences(of: NSHomeDirectory(), with: "~") ?? (kind == .qwen ? L("使用后端默认位置") : L("未设置")))
                    .font(Theme.mono(11)).lineLimit(1).truncationMode(.middle)
                    .padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Theme.fieldBG))
                Button("选择…") { choose() }
                if kind == .qwen && url != nil { Button("清除") { app.paths.set(.qwen, nil) } }
                Button { app.reveal(url) } label: { Image(systemName: "arrow.up.forward.app") }
                    .help("在 Finder 中显示").disabled(url.map { !FileManager.default.fileExists(atPath: $0.path) } ?? true)
            }
            if kind == .model { ModelValidationRow(wizard: wizard) }
            if kind == .backend, let url, !wizard {
                let ok = FileManager.default.fileExists(atPath: url.appendingPathComponent("mlx_indextts/api_server.py").path)
                Label(ok ? L("✓ 已安装 mlx-indextts2") : L("未安装（可在「工具 / 后端」运行安装）"), systemImage: ok ? "checkmark.circle" : "info.circle")
                    .font(Theme.caption).foregroundStyle(ok ? Theme.success : Theme.text2).labelStyle(.titleOnly)
            }
            if [.voices, .takes, .model].contains(kind), let f = GitGuard.check(url), !f.alreadyIgnored {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text("该文件夹在 Git 仓库 \(f.repoRoot.lastPathComponent) 内，声音和权重可能被误提交")
                    Spacer()
                    Button("添加到该仓库的 .gitignore") {
                        do { try GitGuard.addToGitignore(f); gitTick += 1 } catch { app.notify(.error, L("写入 .gitignore 失败"), error.localizedDescription) }
                    }
                    .controlSize(.small)
                }
                .font(Theme.caption).foregroundStyle(Theme.warning)
                .padding(8).background(RoundedRectangle(cornerRadius: 6).fill(Color(hex: 0xFEF6DA)))
                .id(gitTick)
            }
        }
        .padding(.vertical, 4)
        .confirmationDialog("修改角色库目录", isPresented: Binding(get: { askMove != nil }, set: { if !$0 { askMove = nil } })) {
            Button("把现有角色移动到新位置") { changeVoices(move: true) }
            Button("只切换，不移动") { changeVoices(move: false) }
            Button("取消", role: .cancel) { askMove = nil }
        } message: { Text("新位置：\(askMove?.path ?? "")") }
    }

    private func choose() {
        guard let u = Panels.chooseDirectory(title: String(localized: "选择\(kind.title)"), start: app.paths.url(for: kind)) else { return }
        if kind == .voices && !wizard && app.paths.voicesURL != nil && u != app.paths.voicesURL && !app.library.voices.isEmpty {
            askMove = u
            return
        }
        app.paths.set(kind, u)
        guard !wizard else { return }
        switch kind {
        case .voices: app.library.setRoot(u)
        case .takes: app.takes.setRoot(u)
        case .model, .backend, .hfHome, .qwen: app.modelOrBackendChanged()
        }
    }

    private func changeVoices(move: Bool) {
        guard let new = askMove else { return }
        askMove = nil
        if move, let old = app.paths.voicesURL {
            do { try VoiceLibrary.moveAll(from: old, to: new) } catch { app.notify(.error, L("移动失败"), error.localizedDescription); return }
        }
        app.paths.set(.voices, new)
        app.library.setRoot(new)
        app.notify(.success, move ? L("角色已移动到新位置") : L("已切换角色库目录"), new.path)
    }
}

/// 权重目录校验：✓ 有效 / ✗ 缺少文件 / 空目录 →「下载到此文件夹」
struct ModelValidationRow: View {
    @Environment(AppState.self) private var app
    var wizard: Bool
    @State private var result: ModelDirValidator.Result = .empty

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(result.label).font(Theme.caption)
                    .foregroundStyle(result.isValid ? Theme.success : result == .empty ? Theme.text2 : Theme.error)
                Spacer()
                if result == .empty && !app.setup.running {
                    Button("下载到此文件夹（约 2.2GB）") { download() }.controlSize(.small)
                        .help("hf download \(ModelDirValidator.hfRepo) --local-dir <此目录>")
                }
                if !wizard {
                    ModelDirPicker().controlSize(.small)
                }
            }
            if app.setup.running && app.setup.stage.contains(L("权重")) {
                ProgressView(value: app.setup.progress).tint(Theme.accent)
                Text(app.setup.stage).font(Theme.caption).foregroundStyle(Theme.text2)
            }
        }
        .task(id: "\(app.paths.modelURL?.path ?? "")\(app.setup.running)") {
            let u = app.paths.modelURL
            result = await Task.detached { ModelDirValidator.validate(u) }.value
        }
    }

    private func download() {
        if app.backend.isInstalled || BackendManager.findHF() != nil {
            app.setup.downloadModel(paths: app.paths)
        } else {
            app.notify(.info, L("请先安装后端"), L("权重会在安装后端时一并下载"))
        }
    }
}
