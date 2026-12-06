# 后端 API（mlx-indextts2）确认记录

来源：`vanch007/mlx-indextts2` @ `a766636`（2026-08-11），文件 `mlx_indextts/api_server.py`、
`mlx_indextts/runtime.py`、`mlx_indextts/cli.py`、`docs/indextts-2.5.md`。
以下字段均从源码逐项核对，不是猜测。

## 启动

```bash
uv run mlx-indextts-api          # main() 里 uvicorn 写死 host=127.0.0.1, port=7862，没有端口参数
```

**端口不可配置** → App 改为直接启动 uvicorn（`uvicorn` 在 `api` extra 里）：

```bash
uv run uvicorn mlx_indextts.api_server:app --host 127.0.0.1 --port <空闲端口>
```

### 工作目录与输出路径限制（重要）

`OUTPUTS_ROOT = (Path.cwd() / "outputs").resolve()`。`/generate`、`/speaker`、`/batch`、`/audio`
的 `output_path` **必须位于 `<cwd>/outputs/` 下**，否则 400 `Path must be under outputs/`。

→ App 让后端 cwd = 后端代码目录，所有输出先写到 `<backendDir>/outputs/indexvoice/<uuid>.wav|npz`，
完成后由 App **移动**到用户选择的 Takes 目录 / 角色 `.cache/` 目录。输入路径（`ref_audio`、
`emotion_ref_audio`）没有限制，可直接传角色库里的绝对路径。

### 环境变量

| 变量 | 作用（源码位置） |
|---|---|
| `MLX_INDEXTTS_V25_MODEL` | `profile=v25` 时的权重目录（`cli.resolve_default_model`） |
| `HF_HOME` | huggingface_hub 缓存；w2v-bert-2.0、`funasr/campplus` 首次分析原始参考音频时懒加载下载 |
| `HF_ENDPOINT` | HF 镜像 |
| `INDEXTTS_W2V_BERT_DIR` | 可选：本地 w2v-bert 目录；若 `<modelDir>/../facebook-w2v-bert-2.0` 存在会自动使用 |

另外每个请求都带 `model`（绝对路径）和 `profile: "v25"`，所以即使环境变量失效也会用 App 选中的权重。
Qwen 情绪模型没有环境变量，用请求字段 `qwen_emotion_model`（默认相对 cwd 的
`models/qwen0.6bemo4-merge-mlx-8bit`）。

## `GET /health`

只读，不加载模型。模型是第一次 `/generate` 或 `/speaker` 时懒加载。

```json
{ "ok": true, "model": "<已加载路径或 null>", "version": "2.5|null",
  "model_revision": "…|null", "supported_languages": [], "quantization": null }
```

## `POST /generate` → JSON

请求（`GenerateRequest`，全部字段）：

| 字段 | 类型 / 默认 | App 用法 |
|---|---|---|
| `text` | str（必填） | |
| `ref_audio` | str（必填） | `.wav` 或 `speaker_v25.npz` 绝对路径 |
| `output_path` | `"outputs/api_output.wav"` | `outputs/indexvoice/<uuid>.wav` |
| `profile` | `"auto"` | 固定 `"v25"` |
| `model` | null | 当前权重目录绝对路径 |
| `max_tokens` | null（2.5 时 1500） | 高级参数 |
| `max_text_tokens` | 120 | 分段 token 上限 |
| `interval_silence` | 0 | 段间静音 ms |
| `temperature` | null（2.5 时 0.8） | |
| `top_k` 30 / `top_p` 0.8 / `repetition_penalty` 10.0 | | 不暴露 |
| `diffusion_steps` | 16 | |
| `cfg_rate` | 0.7 | |
| `emotion` | str \| {name: w} \| [8 floats] \| null | `"happy"`、`"happy:0.6,sad:0.4"`、`"auto-qwen"` |
| `emo_alpha` | 0.6 | |
| `emotion_ref_audio` | null | 情绪样本 wav |
| `auto_emotion` | false | |
| `use_emo_text` + `emo_text` | false / null | 文字描述情绪（Qwen） |
| `use_random` | false | |
| `qwen_emotion_model` | null | 设置里的 Qwen 目录 |
| `qwen_unload_after` | true | |
| `smooth_emotion` | true | |
| `denoise_ref_audio` / `denoise_emotion_ref_audio` | false（API 默认；runtime 默认 true） | 保持 false |
| `seed` | null | |
| `segment_overlap` | 50 | |
| `speed` | 1.0 | 不用（语速用 duration_factor） |
| `target_duration` | null | 秒 |
| `fit_duration` | false | |
| `max_fit_stretch_ratio` | 2.0 | |
| `language` | `"auto"` | auto/zh/en/ja/es/ar |
| `text_normalization` | true | |
| `duration_factor` | 1.0 | **越大越慢**（S2Mel 目标长度倍率） |
| `use_gpt_latent`, `verbose`, `dynamic_max_tokens`, `tokens_per_char`, `min_max_tokens` | | 不暴露 |

**情绪来源互斥**：`emotion`（非 auto-qwen）、`emotion_ref_audio`、`auto_emotion/use_emo_text/emotion=="auto-qwen"`
三者最多一个，否则 400。都不传 = 跟随参考音频语气（「标准」）。

响应：

```json
{ "output_path": "...", "model": "...", "version": "2.5", "duration_s": 3.21, "elapsed_s": 2.4,
  "rtf": 0.75, "max_tokens": 1500, "target_duration_s": "", "fit_duration": false,
  "fit_duration_applied": false, "fit_duration_skip_reason": "", "language": "zh",
  "language_ambiguous": false, "model_revision": "…",
  "emotion_source": "...", "emotion_json": "...", "dominant_emotion": "...", ... }
```

采样率固定 22050 Hz。错误：400 `{"detail": "..."}`（ValueError），其他异常 500。

## `POST /generate/stream` → `application/x-ndjson`

请求同 `/generate`（`output_path` 被忽略；`fit_duration=true` 会报错）。每行：

```json
{ "segment_index": 0, "segment_count": 3, "sample_rate": 22050, "completed": false,
  "resolved_language": "zh", "audio_wav_base64": "<PCM16 WAV>" }
```

出错时一行 `{"error": "...", "completed": false}`。是**整段完成后**推送，不是 token 级流式。

## `POST /speaker` → JSON

```json
// 请求
{ "ref_audio": "/abs/ref.wav", "output_path": "outputs/indexvoice/<uuid>.npz",
  "profile": "v25", "model": "/abs/model", "text": "" }
// 响应
{ "output_path": "...", "model": "...", "version": "2.5", "elapsed_s": 1.2 }
```

缓存只取参考音频前 15 秒；记录 `model_revision`，换成不同 revision 的权重会报错 → App 遇错删除缓存并重建。

## `GET /audio?path=outputs/...`

返回 wav 文件，路径同样受 `outputs/` 限制。App 与后端同机，直接读文件，不使用此接口。

## 其他

- `POST /batch`、`POST /plan`、`GET /profiles`：App 不使用。
- 后端用一个全局 `threading.Lock` 串行化推理 → App 侧 JobQueue 也是串行，且不会被后端拒绝。
- 权重目录完整性（`docs/indextts-2.5.md` “Converted model contract” + HF 文件列表一致）：
  `config.json config.yaml model_manifest.json gpt.safetensors codec.safetensors s2mel.safetensors
  bigvgan.safetensors multilingual_zh_ja_yue_char_del.tiktoken feat1.pt feat2.pt wav2vec2bert_stats.pt`
  （`conversion_report.json` 有则更好，非必需）。
- 发音标注语法：`<银行|YIN2 HANG2>`（拼音大写+声调）、`<minute|M IH1 . N AH0 T>`（CMU）、`<今日|きょう>`（假名）。
- 官方情绪顺序：happy, angry, sad, afraid, disgusted, melancholic, surprised, calm。
