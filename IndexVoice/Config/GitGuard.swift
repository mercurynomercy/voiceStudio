import Foundation

/// 检测用户选择的目录是否位于某个 Git 仓库内，防止声音/权重被误提交
enum GitGuard {
    struct Finding: Equatable {
        let repoRoot: URL
        let relativePath: String
        let alreadyIgnored: Bool
    }

    static func check(_ dir: URL?) -> Finding? {
        guard let dir else { return nil }
        let fm = FileManager.default
        var cur = dir.standardizedFileURL
        while cur.pathComponents.count > 1 {
            if fm.fileExists(atPath: cur.appendingPathComponent(".git").path) {
                let rel = String(dir.standardizedFileURL.path.dropFirst(cur.path.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                return Finding(repoRoot: cur, relativePath: rel, alreadyIgnored: isIgnored(rel, in: cur))
            }
            cur = cur.deletingLastPathComponent()
        }
        return nil
    }

    private static func gitignoreLine(_ rel: String) -> String { rel.isEmpty ? "*" : "/" + rel + "/" }

    static func isIgnored(_ rel: String, in repo: URL) -> Bool {
        let gi = repo.appendingPathComponent(".gitignore")
        guard let s = try? String(contentsOf: gi, encoding: .utf8) else { return false }
        let lines = Set(s.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) })
        return lines.contains(gitignoreLine(rel)) || lines.contains(rel) || lines.contains(rel + "/")
    }

    static func addToGitignore(_ f: Finding) throws {
        let gi = f.repoRoot.appendingPathComponent(".gitignore")
        var s = (try? String(contentsOf: gi, encoding: .utf8)) ?? ""
        if !s.isEmpty && !s.hasSuffix("\n") { s += "\n" }
        s += "# IndexVoice 数据目录（声音/权重，勿提交）\n" + gitignoreLine(f.relativePath) + "\n"
        try s.write(to: gi, atomically: true, encoding: .utf8)
    }
}
