import Foundation

/// App 自带的角色，与普通角色文件夹格式相同：
///   Resources/BuiltinVoices/<角色名>/       随源码提交
///   Resources/BuiltinVoicesLocal/<角色名>/  仅本机构建（.gitignore 排除，不提交、不分享）
/// 首次遇到时复制到用户的角色库；用户删除后不会再自动恢复。
/// 不包含 .cache/：音色缓存与模型版本相关，首次使用时自动生成。
nonisolated enum BuiltinVoices {
    static var bundleDirs: [URL] {
        guard let r = Bundle.main.resourceURL else { return [] }
        return ["BuiltinVoices", "BuiltinVoicesLocal"].map { r.appendingPathComponent($0, isDirectory: true) }
    }

    /// 角色名 → 包内源文件夹（同名时 BuiltinVoices 优先）
    static var sources: [String: URL] {
        var out: [String: URL] = [:]
        for dir in bundleDirs.reversed() {
            let items = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey],
                                                                      options: [.skipsHiddenFiles])) ?? []
            for u in items where (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                out[u.lastPathComponent] = u
            }
        }
        return out
    }

    static var names: [String] { sources.keys.sorted() }

    /// 把尚未安装过的自带角色复制到角色库。返回本次处理过（已复制或库中已存在）的名字。
    static func install(into root: URL, alreadyInstalled: Set<String>) -> [String] {
        let fm = FileManager.default
        var done: [String] = []
        for (name, src) in sources.sorted(by: { $0.key < $1.key }) where !alreadyInstalled.contains(name) {
            let dst = root.appendingPathComponent(name, isDirectory: true)
            if !fm.fileExists(atPath: dst.path) {
                do {
                    try fm.createDirectory(at: root, withIntermediateDirectories: true)
                    try fm.copyItem(at: src, to: dst)
                } catch { continue }
            }
            done.append(name)
        }
        return done
    }
}
