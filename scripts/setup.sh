#!/bin/bash
# IndexVoice 后端安装脚本。所有路径都由 App 通过环境变量传入，这里不写死任何路径。
#   BACKEND_DIR   后端代码目录（mlx-indextts2 仓库）
#   MODEL_DIR     IndexTTS 2.5 权重目录
#   HF_HOME       依赖小模型缓存
#   DOWNLOAD_MODEL=1  仅当用户选的权重目录为空并点了「下载到此文件夹」时
#   HF_ENDPOINT   可选镜像
# 进度行以 "##PROGRESS <0-100> <说明>" 输出，App 解析用于进度条。
set -euo pipefail

: "${BACKEND_DIR:?BACKEND_DIR 未设置}"
REPO_URL="https://github.com/vanch007/mlx-indextts2.git"
HF_REPO="vanch007/mlx-indextts2-2.5-fp16"
export PATH="$HOME/.local/bin:$HOME/.cargo/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"

progress() { echo "##PROGRESS $1 $2"; }

progress 2 "检查环境"
if [ "$(uname -m)" != "arm64" ]; then echo "错误：只支持 Apple Silicon"; exit 2; fi
if ! command -v git >/dev/null; then echo "错误：缺少 git，请先运行：xcode-select --install"; exit 3; fi
if ! command -v uv >/dev/null; then
  echo "错误：缺少 uv。安装命令：brew install uv"
  echo "      或：curl -LsSf https://astral.sh/uv/install.sh | sh"
  exit 4
fi
echo "uv: $(uv --version)"

progress 5 "获取后端代码"
if [ -d "$BACKEND_DIR/.git" ]; then
  echo "后端目录已存在，执行 git pull"
  git -C "$BACKEND_DIR" pull --ff-only || echo "（git pull 失败，继续使用现有代码）"
elif [ -d "$BACKEND_DIR" ] && [ -n "$(ls -A "$BACKEND_DIR" 2>/dev/null)" ]; then
  echo "错误：$BACKEND_DIR 不是空目录，也不是 git 仓库。请选择空目录或已有的 mlx-indextts2 仓库。"
  exit 5
else
  mkdir -p "$(dirname "$BACKEND_DIR")"
  git clone --depth 1 "$REPO_URL" "$BACKEND_DIR"
fi

progress 25 "安装 Python 依赖（uv sync，首次约 2–5 分钟）"
cd "$BACKEND_DIR"
uv sync --extra v25 --extra api --extra qwen

progress 70 "依赖安装完成"
if [ "${DOWNLOAD_MODEL:-0}" = "1" ]; then
  : "${MODEL_DIR:?MODEL_DIR 未设置}"
  mkdir -p "$MODEL_DIR"
  progress 72 "下载权重（约 2.2GB）"
  if command -v hf >/dev/null; then HF=(hf); else HF=(uv run hf); fi   # huggingface_hub 已是后端依赖
  "${HF[@]}" download "$HF_REPO" --local-dir "$MODEL_DIR"
fi

progress 100 "完成"
echo "安装完成。首次加载时还会自动下载 facebook/w2v-bert-2.0 和 funasr/campplus 到 HF_HOME，会比较慢。"
