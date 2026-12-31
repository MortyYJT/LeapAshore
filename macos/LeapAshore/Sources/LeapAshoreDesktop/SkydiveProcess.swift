import CFNetwork
import Foundation

/// Direct, inherited pipes only. Never pass a key, goal or picture in argv or the process environment.
@MainActor final class SkydiveProcess {
    private let child = Process()
    private let input = Pipe()
    private let output = Pipe()
    private var timer: Task<Void, Never>?
    private var active = false
    private var stopped = false
    private var supervised = false
    private var image: Data?
    private var sink: AsyncThrowingStream<V, Error>.Continuation?
    private(set) var lines: AsyncThrowingStream<V, Error>!
    private let writes = DispatchQueue(label: "site.mortyyjt.leapashore.private-pipe")
    private let folder: URL

    init() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("leap-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        folder = path
    }

    static func systemProxy() -> [String: String] {
        guard let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any],
              let enabled = settings[kCFNetworkProxiesHTTPSEnable as String] as? NSNumber, enabled.boolValue,
              let host = settings[kCFNetworkProxiesHTTPSProxy as String] as? String, !host.isEmpty,
              let port = settings[kCFNetworkProxiesHTTPSPort as String] as? Int, (1...65535).contains(port)
        else { return [:] }
        var address = URLComponents()
        address.scheme = "http"
        address.host = host
        address.port = port
        guard let proxy = address.string else { return [:] }
        return ["HTTPS_PROXY": proxy]
    }

    /// Reserve the CLI argument. No named file ever contains the image bytes.
    func picture(_ jpeg: Data) throws -> URL {
        guard !active, !stopped, image == nil, (1...5_000_000).contains(jpeg.count) else {
            throw Problem("窗口画面不可用，已暂停。")
        }
        image = jpeg
        return folder.appendingPathComponent("window.jpg")
    }

    func start(_ executable: URL, arguments: [String], codex: Bool = false, status: Bool = false,
               appServer: Bool = false) throws {
        guard !active, !stopped else { throw CancellationError() }
        // The app-server consumes JSON lines directly until EOF and owns no execution tools.
        // Only the single-shot advisor invocation needs an extra stdin supervisor.
        supervised = codex && !status && !appServer
        let maxLine = appServer ? 8 * 1024 * 1024 : 131072
        guard image == nil || supervised else { throw Problem("画面与本次请求不匹配。") }
        let (stream, continuation) = AsyncThrowingStream<V, Error>.makeStream(bufferingPolicy: .bufferingOldest(codex ? 32 : 2))
        lines = stream
        sink = continuation
        let streamOut = output.fileHandleForReading
        if supervised {
            let (python, watch) = try Self.supervisor()
            child.executableURL = python
            child.arguments = ["-IBSu", watch.path, executable.path] + arguments
        } else {
            child.executableURL = executable
            child.arguments = appServer ? arguments + ["--log-dir", folder.path] : arguments
        }
        child.currentDirectoryURL = folder
        var env = Self.systemProxy()
        env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
        env["HOME"] = codex ? FileManager.default.homeDirectoryForCurrentUser.path : folder.path
        env["TMPDIR"] = folder.path
        env["LANG"] = "en_US.UTF-8"
        child.environment = env
        // A login status command has no input. It may already have exited by the
        // time run() returns, so never write to its pipe or require isRunning.
        if status { child.standardInput = FileHandle.nullDevice } else { child.standardInput = input }
        child.standardOutput = output
        child.standardError = status ? output.fileHandleForWriting : FileHandle.nullDevice
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try child.run()
        active = true
        // Reader owns this handle until EOF. Small bounded queues keep pause independent of a slow reader.
        DispatchQueue.global(qos: .userInitiated).async { [child] in
            do {
                var buffer = Data()
                // Foundation can wait to fill the entire read before returning.
                // A peer waiting on our acknowledgement must see each line immediately.
                var chunk = [UInt8](repeating: 0, count: 16384)
                while true {
                    let count = chunk.withUnsafeMutableBytes { Darwin.read(streamOut.fileDescriptor, $0.baseAddress, $0.count) }
                    if count == 0 { break }
                    if count < 0 && errno == EINTR { continue }
                    guard count > 0 else { throw Problem("本机管道已关闭。") }
                    buffer.append(contentsOf: chunk.prefix(count))
                    while let end = buffer.firstIndex(of: 10) {
                        let line = Data(buffer[..<end])
                        buffer.removeSubrange(...end)
                        if line.isEmpty { continue }
                        guard line.count <= maxLine else { throw Problem("模型返回的内容过长，已暂停。") }
                        let event = status ? V(String(decoding: line, as: UTF8.self)) : try V.data(line)
                        guard case .enqueued = continuation.yield(event) else { throw Problem("运行时响应积压，已暂停。") }
                    }
                    guard buffer.count <= maxLine else { throw Problem("运行时数据异常，已暂停。") }
                }
                child.waitUntilExit()
                guard buffer.isEmpty, child.terminationStatus == 0 else { throw Problem("运行时中断，请核实结果后再继续。") }
                continuation.finish()
            } catch {
                continuation.finish(throwing: Problem("本机进程通信中断，已停止自动操作。"))
            }
        }
    }
    var running: Bool { active && child.isRunning }
    func clearDeadline() { timer?.cancel(); timer = nil }
    func deadline(_ seconds: Int) {
        timer?.cancel()
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            self?.sink?.finish(throwing: Problem("等候响应超时，请先核对窗口中的结果。"))
            self?.stop()
        }
    }
    func send(_ data: Data, end: Bool = false) async throws {
        guard running else { throw Problem("本机进程已退出。") }
        let handle = input.fileHandleForWriting
        let packet: Data
        if supervised {
            guard end, (1...102_400).contains(data.count) else { throw Problem("订阅请求无效。") }
            var payload = Data("\(image?.count ?? 0) \(data.count)\n".utf8)
            if let image { payload.append(image) }
            image = nil
            payload.append(data)
            packet = payload
        } else {
            packet = data
        }
        let closeAfterWrite = end && !supervised
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            writes.async {
                do {
                    try handle.write(contentsOf: packet)
                    if closeAfterWrite { try handle.close() }
                    continuation.resume()
                } catch { continuation.resume(throwing: Problem("本机管道已关闭，请检查任务状态。")) }
            }
        }
    }
    func send(_ event: V) async throws { try await send(event.encoded + Data([10])) }

    func stop() {
        guard !stopped else { return }
        stopped = true
        image = nil
        timer?.cancel()
        timer = nil
        sink?.finish()
        sink = nil
        // The supervisor owns the CLI's process group. Both stop and a host
        // crash close the pipe. Killing the supervisor first would orphan it.
        if !supervised, active, child.isRunning { _ = Darwin.kill(child.processIdentifier, SIGKILL) }
        active = false
        try? input.fileHandleForWriting.close()
        if FileManager.default.fileExists(atPath: folder.path) {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    private static func supervisor() throws -> (URL, URL) {
        var resources = Bundle.main.resourceURL
        #if DEBUG
        if let assets = ProcessInfo.processInfo.environment["LEAP_TEST_ASSETS"] {
            resources = URL(fileURLWithPath: assets)
        }
        #endif
        guard let base = resources?.appendingPathComponent("SkydiveRuntime") else {
            throw Problem("未找到应用资源，请重新安装客户端。")
        }
        let python = base.appendingPathComponent("bin/python3")
        let watch = base.appendingPathComponent("watch_codex.py")
        guard FileManager.default.isExecutableFile(atPath: python.path),
              FileManager.default.isReadableFile(atPath: watch.path)
        else { throw Problem("缺少随包运行时，请重新安装客户端。") }
        return (python, watch)
    }
}
