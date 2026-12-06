import Foundation

/// 剧本标签与分段：
///   `[停顿 0.5s]`        段间插入静音
///   `[情绪:开心]`         从这里到下一个情绪标签用该情绪（`[情绪:标准]` 恢复）
///   `<银行|YIN2 HANG2>`   发音标注，原样传给后端（docs/indextts-2.5.md）
nonisolated enum ScriptParser {
    struct Segment: Equatable, Sendable {
        var text: String
        var emotion: Emotion??          // nil = 用全局设置；.some(nil) = 标准；.some(e) = 指定情绪
        var pauseAfter: Double
    }

    static let pauseRegex = try! NSRegularExpression(pattern: #"(?i)\[\s*(?:停顿|pause)\s*[:：]?\s*([0-9]*\.?[0-9]+)\s*(s|秒|ms)?\s*\]"#)
    static let emotionRegex = try! NSRegularExpression(pattern: #"(?i)\[\s*(?:情绪|emotion)\s*[:：]\s*([^\]]+?)\s*\]"#)
    static let anyTagRegex = try! NSRegularExpression(pattern: #"(?i)\[\s*(停顿|情绪|pause|emotion)[^\]]*\]|<[^<>|]+\|[^<>]+>"#)

    static let suggestedLength = 300
    static let maxSegmentChars = 150

    /// 不含标签的可读字数（发音标注只计原文）
    static func charCount(_ text: String) -> Int {
        var t = text
        for r in [pauseRegex, emotionRegex] {
            t = r.stringByReplacingMatches(in: t, range: NSRange(t.startIndex..., in: t), withTemplate: "")
        }
        t = (try! NSRegularExpression(pattern: #"<([^<>|]+)\|[^<>]+>"#)).stringByReplacingMatches(in: t, range: NSRange(t.startIndex..., in: t), withTemplate: "$1")
        return t.filter { !$0.isWhitespace }.count
    }

    static func segments(_ text: String) -> [Segment] {
        let ns = text as NSString
        var tokens: [(range: NSRange, kind: String, value: String)] = []
        for m in pauseRegex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            var v = Double(ns.substring(with: m.range(at: 1))) ?? 0.5
            if m.range(at: 2).location != NSNotFound, ns.substring(with: m.range(at: 2)) == "ms" { v /= 1000 }
            tokens.append((m.range, "pause", String(v)))
        }
        for m in emotionRegex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            tokens.append((m.range, "emotion", ns.substring(with: m.range(at: 1))))
        }
        tokens.sort { $0.range.location < $1.range.location }

        var raw: [Segment] = []
        var cursor = 0
        var currentEmotion: Emotion?? = nil
        func flush(upTo loc: Int, pause: Double) {
            let chunk = ns.substring(with: NSRange(location: cursor, length: loc - cursor)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !chunk.isEmpty {
                raw.append(Segment(text: chunk, emotion: currentEmotion, pauseAfter: pause))
            } else if pause > 0, !raw.isEmpty {
                raw[raw.count - 1].pauseAfter += pause
            }
        }
        for t in tokens {
            if t.kind == "pause" {
                flush(upTo: t.range.location, pause: Double(t.value) ?? 0.5)
            } else {
                flush(upTo: t.range.location, pause: 0)
                let v = t.value.trimmingCharacters(in: .whitespaces)
                currentEmotion = (v == "标准" || v.lowercased() == "standard" || v == "无" || v.lowercased() == "none") ? .some(nil) : .some(Emotion.parse(v))
            }
            cursor = t.range.location + t.range.length
        }
        flush(upTo: ns.length, pause: 0)

        // 超过建议长度时按句子再切分（每段 ≤150 字）
        let total = raw.reduce(0) { $0 + charCount($1.text) }
        guard total > suggestedLength else { return raw }
        var out: [Segment] = []
        for seg in raw {
            let parts = splitSentences(seg.text, maxChars: maxSegmentChars)
            for (i, p) in parts.enumerated() {
                out.append(Segment(text: p, emotion: seg.emotion, pauseAfter: i == parts.count - 1 ? seg.pauseAfter : 0.12))
            }
        }
        return out
    }

    /// 中文按 。！？…，英文按 .!? 切句，再合并成 ≤maxChars 的段；不会切开 `<…|…>` 标注
    static func splitSentences(_ text: String, maxChars: Int) -> [String] {
        var sentences: [String] = []
        var cur = ""
        var inAnno = false
        let chars = Array(text)
        for (i, c) in chars.enumerated() {
            cur.append(c)
            if c == "<" { inAnno = true }
            if c == ">" { inAnno = false }
            guard !inAnno else { continue }
            let next: Character? = i + 1 < chars.count ? chars[i + 1] : nil
            let isEnd = "。！？!?；;…\n".contains(c) || (c == "." && (next == nil || next == " " || next == "\n"))
            let nextIsCloser = next.map { "”\"'』」）)…。！？!?".contains($0) } ?? false
            if isEnd && !nextIsCloser {
                let s = cur.trimmingCharacters(in: .whitespacesAndNewlines)
                if !s.isEmpty { sentences.append(s) }
                cur = ""
            }
        }
        let tail = cur.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { sentences.append(tail) }

        var out: [String] = []
        var buf = ""
        for s in sentences {
            if buf.isEmpty { buf = s; continue }
            if buf.count + s.count <= maxChars { buf += (s.first?.isASCII == true ? " " : "") + s } else { out.append(buf); buf = s }
        }
        if !buf.isEmpty { out.append(buf) }
        // 单句仍超长：按逗号再切
        return out.flatMap { s -> [String] in
            guard s.count > maxChars else { return [s] }
            var parts: [String] = []; var b = ""
            for c in s { b.append(c); if "，,、".contains(c) && b.count >= maxChars / 2 { parts.append(b); b = "" } }
            if !b.isEmpty { parts.append(b) }
            return parts
        }
    }

    // MARK: 导入 / 粘贴清理

    /// .srt：去掉序号和时间轴，只保留台词
    static func stripSRT(_ s: String) -> String {
        let timeRe = try! NSRegularExpression(pattern: #"^\d{1,2}:\d{2}:\d{2}[,.]\d{1,3}\s*-->\s*\d{1,2}:\d{2}:\d{2}[,.]\d{1,3}"#)
        return s.components(separatedBy: .newlines).filter { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty || Int(t) != nil { return false }
            return timeRe.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) == nil
        }.map { $0.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression) }
        .joined(separator: "\n")
    }

    /// .md：去掉常见标记
    static func stripMarkdown(_ s: String) -> String {
        var t = s
        for (p, r) in [(#"(?m)^#{1,6}\s*"#, ""), (#"(?m)^\s*[-*+]\s+"#, ""), (#"\*\*|__|`"#, ""), (#"!\[[^\]]*\]\([^)]*\)"#, ""), (#"\[([^\]]+)\]\([^)]*\)"#, "$1")] {
            t = t.replacingOccurrences(of: p, with: r, options: .regularExpression)
        }
        return t
    }

    /// 粘贴并清理：去多余空行和特殊符号
    static func clean(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "\r\n", with: "\n")
        t = t.unicodeScalars.filter { sc in
            if sc.properties.isEmojiPresentation { return false }
            if (0x2600...0x27BF).contains(sc.value) || (0x2190...0x21FF).contains(sc.value) || (0x25A0...0x25FF).contains(sc.value) { return false }
            if "★☆●○◆◇■□▲△※#*~^|_".unicodeScalars.contains(sc) { return false }
            return true
        }.map(String.init).joined()
        t = t.replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\n\s*\n+"#, with: "\n", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: 长文本项目

    /// `[角色名|情绪] 台词`；没有前缀的行沿用默认
    struct ProjectLine: Sendable { var voice: String?; var emotion: Emotion??; var text: String }

    static func projectLines(_ s: String) -> [ProjectLine] {
        let prefix = try! NSRegularExpression(pattern: #"^\s*\[([^\]|]*)(?:\|([^\]]*))?\]\s*"#)
        var out: [ProjectLine] = []
        for para in s.components(separatedBy: .newlines) {
            let line = para.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            var voice: String?; var emo: Emotion?? = nil; var body = line
            let ns = line as NSString
            if let m = prefix.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)),
               !Self.isTagWord(ns.substring(with: m.range(at: 1))) {
                let v = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
                voice = v.isEmpty ? nil : v
                if m.range(at: 2).location != NSNotFound {
                    let e = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
                    emo = (e == "标准" || e.lowercased() == "standard") ? .some(nil) : .some(Emotion.parse(e))
                }
                body = ns.substring(from: m.range.location + m.range.length)
            }
            for piece in splitSentences(body, maxChars: maxSegmentChars) {
                out.append(ProjectLine(voice: voice, emotion: emo, text: piece))
            }
        }
        return out
    }

    /// 行首 `[...]` 是停顿 / 情绪标签而不是角色名
    static func isTagWord(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespaces).lowercased()
        return ["停顿", "情绪", "pause", "emotion"].contains { t.hasPrefix($0) }
    }
}
