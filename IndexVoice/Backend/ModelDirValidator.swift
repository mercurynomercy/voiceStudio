import Foundation

/// 权重目录校验。文件列表来自 docs/indextts-2.5.md “Converted model contract”
/// 与 HF vanch007/mlx-indextts2-2.5-fp16 的文件列表（两者一致）。
/// mlx-community/IndexTTS-2.5-fp16 多一个 model.safetensors（w2v-bert），同样有效。
nonisolated enum ModelDirValidator {
    static let requiredFiles = [
        "config.json", "config.yaml", "model_manifest.json",
        "gpt.safetensors", "codec.safetensors", "s2mel.safetensors", "bigvgan.safetensors",
        "multilingual_zh_ja_yue_char_del.tiktoken",
        "feat1.pt", "feat2.pt", "wav2vec2bert_stats.pt",
    ]
    static let hfRepo = "vanch007/mlx-indextts2-2.5-fp16"

    enum Result: Equatable {
        case valid(sizeBytes: Int64)
        case empty          // 目录不存在或为空 → 显示「下载到此文件夹」
        case missing([String])

        var isValid: Bool { if case .valid = self { true } else { false } }
        var label: String {
            switch self {
            case .valid(let s): String(localized: "✓ 有效（\(ByteCountFormatter.string(fromByteCount: s, countStyle: .file))）")
            case .empty: L("目录为空，可下载权重到此文件夹")
            case .missing(let m): L("✗ 缺少 ") + m.joined(separator: "、")
            }
        }
    }

    nonisolated static func validate(_ dir: URL?) -> Result {
        guard let dir else { return .empty }
        let fm = FileManager.default
        let contents = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).filter { !$0.hasPrefix(".") }
        if contents.isEmpty { return .empty }
        let missing = requiredFiles.filter { !contents.contains($0) }
        if !missing.isEmpty { return .missing(missing) }
        var total: Int64 = 0
        for f in contents {
            total += (try? fm.attributesOfItem(atPath: dir.appendingPathComponent(f).path)[.size] as? Int64) ?? 0
        }
        return .valid(sizeBytes: total)
    }
}
