import Foundation

/// 与 mlx_indextts/api_server.py `GenerateRequest` 字段一一对应（见 docs/backend-api.md）。
/// 只编码非 nil 字段，其余使用后端默认值。
nonisolated struct GenerateRequest: Encodable, Sendable {
    var text: String
    var refAudio: String
    var outputPath: String
    var profile = "v25"
    var model: String?
    var language = "auto"
    var emotion: String?
    var emoAlpha: Double = 0.6
    var emotionRefAudio: String?
    var useEmoText: Bool?
    var emoText: String?
    var qwenEmotionModel: String?
    var seed: Int?
    var temperature: Double?
    var diffusionSteps: Int = 16
    var cfgRate: Double = 0.7
    var maxTokens: Int?
    var durationFactor: Double = 1.0
    var targetDuration: Double?
    var fitDuration: Bool = false
    var textNormalization = true
    var interval_silence: Int?

    enum CodingKeys: String, CodingKey {
        case text, profile, model, language, emotion, seed, temperature
        case refAudio = "ref_audio", outputPath = "output_path", emoAlpha = "emo_alpha"
        case emotionRefAudio = "emotion_ref_audio", useEmoText = "use_emo_text", emoText = "emo_text"
        case qwenEmotionModel = "qwen_emotion_model", diffusionSteps = "diffusion_steps", cfgRate = "cfg_rate"
        case maxTokens = "max_tokens", durationFactor = "duration_factor", targetDuration = "target_duration"
        case fitDuration = "fit_duration", textNormalization = "text_normalization"
        case interval_silence
    }
}

nonisolated struct GenerateResponse: Decodable, Sendable {
    var outputPath: String
    var durationS: Double?
    var elapsedS: Double?
    var rtf: Double?
    var language: String?
    var emotionSource: String?
    var dominantEmotion: String?

    enum CodingKeys: String, CodingKey {
        case outputPath = "output_path", durationS = "duration_s", elapsedS = "elapsed_s", rtf, language
        case emotionSource = "emotion_source", dominantEmotion = "dominant_emotion"
    }
}

nonisolated struct SpeakerRequest: Encodable, Sendable {
    var refAudio: String
    var outputPath: String
    var profile = "v25"
    var model: String?
    enum CodingKeys: String, CodingKey { case refAudio = "ref_audio", outputPath = "output_path", profile, model }
}

nonisolated struct SpeakerResponse: Decodable, Sendable {
    var outputPath: String
    var elapsedS: Double?
    enum CodingKeys: String, CodingKey { case outputPath = "output_path", elapsedS = "elapsed_s" }
}

nonisolated struct HealthResponse: Decodable, Sendable {
    var ok: Bool
    var model: String?
    var version: String?
}

nonisolated struct MemoryResponse: Decodable, Sendable {
    var footprintMb: Int?
    var loaded: Bool?

    enum CodingKeys: String, CodingKey {
        case footprintMb = "footprint_mb", loaded
    }
}

nonisolated struct UnloadResponse: Decodable, Sendable {
    var unloaded: Bool?
    var busy: Bool?
    var footprintBeforeMb: Int?
    var footprintAfterMb: Int?

    enum CodingKeys: String, CodingKey {
        case unloaded, busy
        case footprintBeforeMb = "footprint_before_mb", footprintAfterMb = "footprint_after_mb"
    }
}

nonisolated struct StreamEvent: Decodable, Sendable {
    var segmentIndex: Int?
    var segmentCount: Int?
    var sampleRate: Int?
    var completed: Bool?
    var audioWavBase64: String?
    var error: String?
    enum CodingKeys: String, CodingKey {
        case segmentIndex = "segment_index", segmentCount = "segment_count", sampleRate = "sample_rate"
        case completed, audioWavBase64 = "audio_wav_base64", error
    }
}

nonisolated struct APIError: LocalizedError, Sendable {
    var message: String
    var errorDescription: String? { message }
}
