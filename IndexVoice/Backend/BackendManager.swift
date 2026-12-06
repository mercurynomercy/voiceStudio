import Foundation
import Observation
import Darwin

enum BackendStatus: Equatable {
    case notInstalled, stopped, starting, ready, error(String)
    var label: String {
        switch self {
        case .notInstalled: L("未安装")
        case .stopped: L("已停止")
        case .starting: L("启动中")
        case .ready: L("就绪")
        case .error: L("错误")
        }
    }
    var isReady: Bool { self == .ready }
}

/// 管理 Python 推理服务子进程。
/// 启动命令：`<backendDir>/.venv/bin/python -m uvicorn mlx_indextts.api_server:app --port N`
/// （与 `uv run mlx-indextts-api` 等价，但 main() 写死了 7862，见 docs/backend-api.md；
///   直接用 venv 的 python 只有一个进程，退出时不会留下孤儿 Python 进程）
@Observable
final class BackendManager {
    private(set) var status: BackendStatus = .stopped
    private(set) var port: Int = 7862
    private(set) var logLines: [String] = []
    private(set) var lastRTF: Double?
    private(set) var lastElapsed: Double?
    private(set) var loadedModel: String?
    private(set) var pythonVersion = ""
    private(set) var uvVersion = ""

    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var intentionalStop = false
    @ObservationIgnored private var restartedOnce = false
    @ObservationIgnored private var healthTask: Task<Void, Never>?
    @ObservationIgnored private var idleTask: Task<Void, Never>?
    @ObservationIgnored private var logHandle: FileHandle?
    @ObservationIgnored private let paths: PathsStore
    @ObservationIgnored private var startedAt = Date()
    private let maxLines = 2000

    var onError: ((String) -> Void)?

    init(paths: PathsStore) {
        self.paths = paths
        refreshInstalledState()
    }

    var client: TTSClient? {
        guard let b = paths.backendURL else { return nil }
        return TTSClient(baseURL: URL(string: "http://127.0.0.1:\(port)")!, backendDir: b)
    }

    var venvPython: URL? { paths.backendURL?.appendingPathComponent(".venv/bin/python") }

    var isInstalled: Bool {
        guard let b = paths.backendURL else { return false }
        let fm = FileManager.default
        return fm.fileExists(atPath: b.appendingPathComponent("mlx_indextts/api_server.py").path)
            && fm.fileExists(atPath: b.appendingPathComponent(".venv/bin/python").path)
    }

    func refreshInstalledState() {
        if process == nil { status = isInstalled ? .stopped : .notInstalled }
    }

    static func findUV() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        for p in ["\(home)/.local/bin/uv", "/opt/homebrew/bin/uv", "/usr/local/bin/uv", "\(home)/.cargo/bin/uv"]
        where FileManager.default.isExecutableFile(atPath: p) { return URL(fileURLWithPath: p) }
        return nil
    }

    static func findHF() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        for p in ["\(home)/.local/bin/hf", "/opt/homebrew/bin/hf", "/usr/local/bin/hf"]
        where FileManager.default.isExecutableFile(atPath: p) { return URL(fileURLWithPath: p) }
        return nil
    }

    // MARK: 环境变量

    func environment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        env["PATH"] = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        if let m = paths.modelURL { env["MLX_INDEXTTS_V25_MODEL"] = m.path }
        if let h = paths.hfHomeURL { env["HF_HOME"] = h.path }
        let ep = paths.config.hfEndpoint.trimmingCharacters(in: .whitespaces)
        if !ep.isEmpty { env["HF_ENDPOINT"] = ep } else { env.removeValue(forKey: "HF_ENDPOINT") }
        env["PYTHONUNBUFFERED"] = "1"
        env["TOKENIZERS_PARALLELISM"] = "false"
        env["INDEXVOICE_PARENT_PID"] = "\(ProcessInfo.processInfo.processIdentifier)"
        return env
    }

    // MARK: 启动 / 停止

    func start() {
        guard process == nil else { return }
        guard isInstalled, let backend = paths.backendURL else { status = .notInstalled; return }
        guard ModelDirValidator.validate(paths.modelURL).isValid else {
            status = .error(String(localized: "权重目录无效：\(paths.modelURL?.path ?? L("未设置"))"))
            return
        }
        killStalePID()
        port = Self.freePort(startingAt: 7862)
        intentionalStop = false
        startedAt = Date()
        status = .starting
        openLogFile()
        append(String(localized: "[IndexVoice] 启动后端：端口 \(String(port))，权重 \(paths.modelURL?.path ?? "-")"))

        let p = Process()
        p.currentDirectoryURL = backend
        p.environment = environment()
        // 父进程看门狗：App 以任何方式退出（包括崩溃 / kill -9）后，后端 1 秒内自行退出，不留孤儿 Python 进程
        let watchdog = """
        import os, sys, threading, time, runpy
        _ppid = int(os.environ.get("INDEXVOICE_PARENT_PID", os.getppid()))
        def _watch():
            while True:
                time.sleep(1)
                try: os.kill(_ppid, 0)
                except OSError: os._exit(0)
        threading.Thread(target=_watch, daemon=True).start()
        sys.argv = ["uvicorn", "mlx_indextts.api_server:app", "--host", "127.0.0.1", "--port", "\(port)"]
        runpy.run_module("uvicorn", run_name="__main__")
        """
        let pyArgs = ["-c", watchdog]
        if let py = venvPython, FileManager.default.isExecutableFile(atPath: py.path) {
            p.executableURL = py
            p.arguments = pyArgs
        } else if let uv = Self.findUV() {
            p.executableURL = uv
            p.arguments = ["run", "python"] + pyArgs
        } else {
            status = .error(L("找不到 uv，请先运行：brew install uv"))
            return
        }
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            guard !data.isEmpty else { h.readabilityHandler = nil; return }
            let text = String(decoding: data, as: UTF8.self)
            Task { @MainActor in self?.appendChunk(text) }
        }
        p.terminationHandler = { [weak self] proc in
            let code = proc.terminationStatus
            Task { @MainActor in self?.handleTermination(code: code) }
        }
        do {
            try p.run()
            process = p
            try? "\(p.processIdentifier)".write(to: pidURL, atomically: true, encoding: .utf8)
            startHealthPolling()
        } catch {
            status = .error(String(localized: "无法启动后端：\(error.localizedDescription)"))
        }
    }

    /// SIGTERM，3 秒后仍未退出则 SIGKILL
    func stop() async {
        guard let p = process else { return }
        intentionalStop = true
        healthTask?.cancel()
        let pid = p.processIdentifier
        p.terminate()
        for _ in 0..<30 where p.isRunning { try? await Task.sleep(for: .milliseconds(100)) }
        if p.isRunning { kill(pid, SIGKILL) }
        process = nil
        try? FileManager.default.removeItem(at: pidURL)
        status = isInstalled ? .stopped : .notInstalled
        loadedModel = nil
        append(L("[IndexVoice] 后端已停止"))
    }

    /// App 退出时同步调用
    func stopSync() {
        guard let p = process else { return }
        intentionalStop = true
        let pid = p.processIdentifier
        p.terminate()
        let deadline = Date().addingTimeInterval(3)
        while p.isRunning && Date() < deadline { usleep(50_000) }
        if p.isRunning { kill(pid, SIGKILL) }
        try? FileManager.default.removeItem(at: pidURL)
    }

    func restart() async {
        await stop()
        restartedOnce = false
        start()
    }

    /// 等待就绪（必要时启动），供任务队列调用
    func ensureReady(timeout: TimeInterval = 180) async throws {
        if status.isReady { touch(); return }
        if process == nil { start() }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if status.isReady { touch(); return }
            if case .error(let m) = status { throw APIError(message: m) }
            if status == .notInstalled { throw APIError(message: L("后端未安装，请在「工具 / 后端」页运行安装")) }
            try await Task.sleep(for: .milliseconds(300))
        }
        throw APIError(message: L("后端启动超时"))
    }

    func recordGeneration(rtf: Double?, elapsed: Double?) {
        lastRTF = rtf; lastElapsed = elapsed
        touch()
    }

    // MARK: 空闲卸载（后端没有 unload 接口，通过停止进程释放内存；下次任务自动启动）

    func touch() {
        idleTask?.cancel()
        let minutes = paths.config.idleUnloadMinutes
        guard minutes > 0 else { return }
        idleTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Double(minutes) * 60))
            guard !Task.isCancelled, let self else { return }
            self.append(String(localized: "[IndexVoice] 空闲 \(minutes) 分钟，卸载模型"))
            await self.stop()
        }
    }

    // MARK: 健康检查

    private func startHealthPolling() {
        healthTask?.cancel()
        healthTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, let client = self.client else { return }
                do {
                    let h = try await client.health()
                    if h.ok {
                        if self.status != .ready {
                            self.append(String(format: L("[IndexVoice] 后端就绪（%.1f 秒）"), Date().timeIntervalSince(self.startedAt)))
                            self.restartedOnce = false
                            self.touch()
                        }
                        self.status = .ready
                        self.loadedModel = h.model
                    }
                } catch {
                    if self.status == .ready { self.status = .starting }
                }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func handleTermination(code: Int32) {
        healthTask?.cancel()
        process = nil
        try? FileManager.default.removeItem(at: pidURL)
        if intentionalStop { return }
        append(String(localized: "[IndexVoice] 后端进程退出，代码 \(code)"))
        if !restartedOnce {
            restartedOnce = true
            append(L("[IndexVoice] 自动重启一次"))
            start()
        } else {
            let tail = logLines.suffix(5).joined(separator: "\n")
            status = .error(String(localized: "后端崩溃（退出代码 \(code)）"))
            onError?(String(localized: "后端崩溃，已停止自动重启。\n\(tail)"))
        }
    }

    // MARK: 版本信息

    func refreshVersions() async {
        let env = environment()
        let py = venvPython
        let uv = Self.findUV()
        let pyV = await Task.detached { () -> String in
            guard let py else { return "" }
            return Self.runCapture(py, ["--version"], env: env)
        }.value
        let uvV = await Task.detached { () -> String in
            guard let uv else { return L("未安装") }
            return Self.runCapture(uv, ["--version"], env: env)
        }.value
        pythonVersion = pyV; uvVersion = uvV
    }

    nonisolated static func runCapture(_ exe: URL, _ args: [String], env: [String: String]) -> String {
        let p = Process(); p.executableURL = exe; p.arguments = args; p.environment = env
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
        do { try p.run() } catch { return "" }
        p.waitUntilExit()
        return String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: 日志（环形缓冲 2000 行 + logs/backend.log）

    @ObservationIgnored private var partial = ""

    private func appendChunk(_ text: String) {
        let combined = partial + text.replacingOccurrences(of: "\r", with: "\n")
        var lines = combined.components(separatedBy: "\n")
        partial = lines.removeLast()
        for l in lines where !l.isEmpty { append(l) }
    }

    func append(_ line: String) {
        logLines.append(line)
        if logLines.count > maxLines { logLines.removeFirst(logLines.count - maxLines) }
        logHandle?.write(Data((line + "\n").utf8))
    }

    func clearLog() { logLines.removeAll() }

    var logFileURL: URL { PathsStore.logsDir.appendingPathComponent("backend.log") }

    private func openLogFile() {
        if logHandle != nil { return }
        let u = logFileURL
        // 超过 10MB 轮转
        if let s = try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? Int, s > 10_000_000 {
            try? FileManager.default.removeItem(at: u.appendingPathExtension("1"))
            try? FileManager.default.moveItem(at: u, to: u.appendingPathExtension("1"))
        }
        if !FileManager.default.fileExists(atPath: u.path) { FileManager.default.createFile(atPath: u.path, contents: nil) }
        logHandle = try? FileHandle(forWritingTo: u)
        _ = try? logHandle?.seekToEnd()
    }

    // MARK: 进程/端口工具

    private var pidURL: URL { PathsStore.appSupport.appendingPathComponent("backend.pid") }

    /// 上次异常退出残留的后端进程
    private func killStalePID() {
        guard let s = try? String(contentsOf: pidURL, encoding: .utf8), let pid = Int32(s.trimmingCharacters(in: .whitespacesAndNewlines)) else { return }
        var buf = [CChar](repeating: 0, count: 4096)
        if proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 {
            let path = String(decoding: buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            if path.contains("python") {
                kill(pid, SIGKILL)
                append(String(localized: "[IndexVoice] 清理残留后端进程 \(pid)"))
                // 等进程真正退出、端口释放
                for _ in 0..<30 where Darwin.kill(pid, 0) == 0 { usleep(100_000) }
            }
        }
        try? FileManager.default.removeItem(at: pidURL)
    }

    nonisolated static func freePort(startingAt start: Int) -> Int {
        for p in start..<(start + 100) where isPortFree(p) { return p }
        return start
    }

    nonisolated static func isPortFree(_ port: Int) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port).bigEndian)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let r = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        return r == 0
    }
}
