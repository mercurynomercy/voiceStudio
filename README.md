# IndexVoice

基于 [IndexTTS 2.5（MLX 版，vanch007/mlx-indextts2）](https://github.com/vanch007/mlx-indextts2) 的 macOS 原生本地声音克隆与配音工具。只支持 Apple Silicon，完全本地运行。

## 构建

```bash
brew install xcodegen uv
xcodegen generate
xcodebuild -project IndexVoice.xcodeproj -scheme IndexVoice -derivedDataPath build build
open build/Build/Products/Debug/IndexVoice.app
```

安装到「应用程序」（Release 构建，不含调试钩子）：

```bash
xcodebuild -project IndexVoice.xcodeproj -scheme IndexVoice -configuration Release -derivedDataPath build build
osascript -e 'quit app "IndexVoice"'
rm -rf /Applications/IndexVoice.app && cp -R build/Build/Products/Release/IndexVoice.app /Applications/
open /Applications/IndexVoice.app
```

要求：macOS 14+、Xcode 16+（Swift 6，默认 MainActor 隔离）。关闭 App Sandbox，保留 Hardened Runtime。

## 首次启动

初始化向导：

1. **选择存储位置**：角色库、输出、IndexTTS 权重、后端代码、Qwen 情绪模型、HF 缓存。全部由你选择，App 只在
   `~/Library/Application Support/IndexVoice/config.json` 保存配置。
2. **检测环境**：git、uv、hf。
3. **一键安装**：运行 `scripts/setup.sh`（clone 后端 → `uv sync --extra v25 --extra api --extra qwen` →
   权重目录为空时 `hf download vanch007/mlx-indextts2-2.5-fp16`）。

权重也可以用 `mlx-community/IndexTTS-2.5-fp16`。两者的核心文件相同，后者多一个 2.3GB 的 w2v-bert
`model.safetensors`，这个后端用不到。

## 数据与代码分离

源码仓库里没有任何声音、生成结果或权重。只想打进自己构建的 App 的自带角色，放在 `IndexVoice/Resources/BuiltinVoicesLocal/`（已被 git 忽略）。`.gitignore` 忽略 `Voices/ Takes/ models/ *.wav *.npz *.safetensors .cache/`。
如果你选的数据目录位于某个 Git 仓库内，App 会显示警告，并可以一键写入该仓库的 `.gitignore`。

角色文件夹格式见需求文档第 2.2 节：`avatar.png`、`ref.wav`、`ref.txt`、`meta.json`、`emotions/`（8 种情绪样本 + `manifest.json`）、
`.cache/speaker_v25.npz` 和 `.cache/ref.hash`。

## 后端

见 [docs/backend-api.md](docs/backend-api.md)（字段来自源码核对）。要点：

- `mlx-indextts-api` 的端口写死为 7862，所以 App 用 `.venv/bin/python` 直接运行 uvicorn，自动挑选空闲端口。
- 后端只能写 `<backendDir>/outputs/` 下的文件，所以 App 先把结果生成到 `outputs/indexvoice/`，再移动到你选的目录。
- 子进程带父进程看门狗：App 以任何方式退出（包括崩溃和 `kill -9`），后端都会在 1 秒内自行退出。

## 开发调试（仅 Debug 构建）

往 `~/Library/Application Support/IndexVoice/debug-cmd.txt` 写入命令，每行一条，App 会轮询执行：
`snapshot:/path.png`、`status`、`tab:1..6`、`select:角色名`、`text:…`、`synth`、`emotion:happy`、`samples`、`finish-setup`。
`snapshot` 由 App 自己渲染窗口，不需要屏幕录制权限。

注意：ad-hoc 签名每次重新构建，macOS 都会重新询问是否允许访问「文稿」文件夹。授权弹窗没点之前，读取 `~/Documents` 下的角色库会一直阻塞。
用固定的开发者证书签名可以避免反复询问。
