import Foundation
import Observation

/// 内置朗读稿 + 情绪示例句。默认来自 Bundle 的 Scripts.json；
/// 用户在设置里修改后写入 Application Support/IndexVoice/Scripts.json 覆盖。
struct ScriptsData: Codable, Equatable {
    struct Pair: Codable, Equatable { var zh: String; var en: String }
    var referenceScripts: [String: [String]]
    var recordingTips: [String]
    var emotionSentences: [String: Pair]
}

@Observable
final class ScriptsStore {
    private static var userURL: URL { PathsStore.appSupport.appendingPathComponent("Scripts.json") }
    private(set) var data: ScriptsData

    init() {
        if let d = try? Data(contentsOf: Self.userURL), let s = try? JSONDecoder().decode(ScriptsData.self, from: d) {
            data = s
        } else {
            data = Self.bundled
        }
    }

    static var bundled: ScriptsData {
        guard let u = Bundle.main.url(forResource: "Scripts", withExtension: "json"),
              let d = try? Data(contentsOf: u),
              let s = try? JSONDecoder().decode(ScriptsData.self, from: d)
        else { return ScriptsData(referenceScripts: [:], recordingTips: [], emotionSentences: [:]) }
        return s
    }

    func update(_ new: ScriptsData) {
        data = new
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        if let d = try? enc.encode(new) { try? d.write(to: Self.userURL, options: .atomic) }
    }

    func resetToDefault() {
        try? FileManager.default.removeItem(at: Self.userURL)
        data = Self.bundled
    }

    /// 情绪示例句；没有对应语言时返回 nil（调用方回退到 ref.txt）
    func sentence(for e: Emotion, language: String) -> String? {
        guard let p = data.emotionSentences[e.rawValue] else { return nil }
        switch language {
        case "zh": return p.zh
        case "en": return p.en
        default: return nil
        }
    }

    func randomReferenceScript(language: String, excluding: String? = nil) -> String {
        let list = data.referenceScripts[language] ?? data.referenceScripts["zh"] ?? []
        let pool = list.filter { $0 != excluding }
        return pool.randomElement() ?? list.first ?? ""
    }
}
