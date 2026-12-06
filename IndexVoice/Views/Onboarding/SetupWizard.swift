import SwiftUI

/// 初始化向导：选择存储位置 → 检测环境 → 一键安装 → 启动后端
struct SetupWizard: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var step = 0
    @State private var uvPath: String?
    @State private var gitOK = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Logo()
                VStack(alignment: .leading, spacing: 2) {
                    Text("欢迎使用 IndexVoice").font(.system(size: 18, weight: .semibold))
                    Text("基于 IndexTTS 2.5 的本地声音克隆，全部在这台 Mac 上运行").font(Theme.caption).foregroundStyle(Theme.text2)
                }
                Spacer()
                Text("第 \(step + 1) / 3 步").font(Theme.caption).foregroundStyle(Theme.text3)
            }
            .padding(24)
            Divider()

            Group {
                switch step {
                case 0: storageStep
                case 1: envStep
                default: installStep
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            Divider()
            HStack {
                if step == 0 {
                    Text("数据与代码分离：角色、作品、权重都只放在你选的文件夹里").font(Theme.caption).foregroundStyle(Theme.text3)
                }
                Spacer()
                if step > 0 && !app.setup.running { Button("上一步") { step -= 1 } }
                switch step {
                case 0:
                    Button("下一步") { app.paths.finalizeSetup(); app.paths.config.setupCompleted = false; checkEnv(); step = 1 }
                        .buttonStyle(.primary)
                case 1:
                    Button("下一步") { step = 2 }.buttonStyle(.primary).disabled(uvPath == nil || !gitOK)
                default:
                    if app.backend.isInstalled && !app.setup.running {
                        Button("完成") { finish() }.buttonStyle(.primary)
                    }
                }
            }
            .padding(.horizontal, 24).frame(height: 60)
        }
        .frame(width: 760, height: 640)
        .background(Theme.mainBG)
    }

    // MARK: 1 存储位置

    private var storageStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("选择存储位置").font(.system(size: 15, weight: .semibold))
                Text("每一项都可以之后在 设置 › 存储位置 中修改。").font(Theme.caption).foregroundStyle(Theme.text2)
                ForEach(PathKind.allCases) { k in
                    PathRow(kind: k, wizard: true)
                    if k != PathKind.allCases.last { Divider() }
                }
                HStack {
                    Text("HF 镜像（可选）").font(.system(size: 13, weight: .medium))
                    TextField("例如 https://hf-mirror.com", text: Binding(get: { app.paths.config.hfEndpoint }, set: { app.paths.config.hfEndpoint = $0 }))
                        .textFieldStyle(.roundedBorder)
                }
                .padding(.top, 6)
            }
            .padding(24)
        }
    }

    // MARK: 2 环境检测

    private var envStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("检测环境").font(.system(size: 15, weight: .semibold))
            check("Apple Silicon", ok: true, detail: "arm64")
            check("git", ok: gitOK, detail: gitOK ? L("已安装") : L("缺少 git，请在终端运行：xcode-select --install"))
            check("uv", ok: uvPath != nil, detail: uvPath ?? L("缺少 uv，请在终端运行：brew install uv"))
            check("hf（Hugging Face CLI）", ok: true,
                  detail: BackendManager.findHF()?.path ?? L("未单独安装；将使用后端环境自带的 hf（huggingface_hub）。也可：pip install -U \"huggingface_hub[hf_xet]\""))
            let m = ModelDirValidator.validate(app.paths.modelURL)
            check(L("IndexTTS 2.5 权重"), ok: m.isValid, warn: !m.isValid, detail: m.isValid ? m.label : String(localized: "将在安装时下载到 \(app.paths.modelURL?.path ?? "")（约 2.2GB）"))
            Button("重新检测") { checkEnv() }.buttonStyle(.ghost)
        }
        .padding(24)
    }

    private func check(_ t: String, ok: Bool, warn: Bool = false, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: ok ? "checkmark.circle.fill" : warn ? "arrow.down.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(ok ? Theme.success : warn ? Theme.accent : Theme.error)
            VStack(alignment: .leading, spacing: 2) {
                Text(t).font(.system(size: 13, weight: .medium))
                Text(detail).font(Theme.caption).foregroundStyle(Theme.text2).textSelection(.enabled)
            }
        }
    }

    private func checkEnv() {
        uvPath = BackendManager.findUV()?.path
        gitOK = FileManager.default.isExecutableFile(atPath: "/usr/bin/git") && FileManager.default.fileExists(atPath: "/Library/Developer/CommandLineTools") || FileManager.default.fileExists(atPath: "/Applications/Xcode.app")
    }

    // MARK: 3 安装

    private var installStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("安装推理后端").font(.system(size: 15, weight: .semibold))
            if app.backend.isInstalled && !app.setup.running && app.setup.exitCode == nil {
                Label("后端已安装在 \(app.paths.backendURL?.path ?? "")", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.success)
                if !ModelDirValidator.validate(app.paths.modelURL).isValid {
                    ModelValidationRow(wizard: true)
                }
            } else {
                Text(L("将执行：git clone mlx-indextts2 → uv sync --extra v25 --extra api --extra qwen") +
                     (ModelDirValidator.validate(app.paths.modelURL) == .empty ? L(" → hf download 权重（约 2.2GB）") : ""))
                    .font(Theme.caption).foregroundStyle(Theme.text2)
            }
            SetupProgressView()
            Label("运行时还会自动下载 facebook/w2v-bert-2.0 和 funasr/campplus 到 HF 缓存目录，首次加载较慢（约 1–2 分钟）。",
                  systemImage: "info.circle")
                .font(Theme.caption).foregroundStyle(Theme.text2)
            HStack {
                Spacer()
                if app.setup.running {
                    Button("取消") { app.setup.cancel() }
                } else if !app.backend.isInstalled || app.setup.exitCode != nil && !app.setup.succeeded {
                    Button(app.setup.exitCode == nil ? L("一键安装") : L("重试")) {
                        app.setup.runSetup(paths: app.paths, downloadModel: ModelDirValidator.validate(app.paths.modelURL) == .empty)
                    }
                    .buttonStyle(.primary)
                }
            }
        }
        .padding(24)
        .onChange(of: app.setup.running) { _, r in
            if !r { app.backend.refreshInstalledState() }
        }
    }

    private func finish() {
        app.paths.finalizeSetup()
        app.applyPaths()
        app.backend.start()
        dismiss()
    }
}
