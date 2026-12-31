import Foundation
import UniformTypeIdentifiers

private final class FixedOrigin: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) { completionHandler(nil) }
}

struct ModelKey: Codable {
    let provider: String
    let secret: String
}

struct Part: Sendable {
    let bytes: Data
    let mime: String
    let filename: String
    static func read(_ url: URL) async throws -> Part {
        try await Task.detached(priority: .userInitiated) {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let attributes = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .contentTypeKey])
            guard attributes.isRegularFile == true, (attributes.fileSize ?? 0) > 0 else {
                throw Problem("请选择非空文件。")
            }
            guard (attributes.fileSize ?? 0) <= 20 * 1024 * 1024 else { throw Problem("这个文件超过 20 MB，请先缩小文件。") }
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            return Part(
                bytes: data, mime: attributes.contentType?.preferredMIMEType ?? "application/octet-stream",
                filename: url.lastPathComponent)
        }.value
    }
}

final class API: @unchecked Sendable {
    static let site = "https://leapashore.mortyyjt.site"
    private var origin = API.site
    #if DEBUG
        var isolated: Bool { origin.hasPrefix("http://127.0.0.1:") }
        /// The test process can use a newly created loopback API and a separate, nonpersistent cookie jar.
        convenience init(testPort: UInt16) {
            self.init(config: .ephemeral)
            origin = "http://127.0.0.1:\(testPort)"
        }
    #endif
    let session: URLSession
    let readOnly: Bool
    init(config: URLSessionConfiguration = .default, readOnly: Bool = false) {
        config.timeoutIntervalForRequest = 40
        // A stream may include several local subscription inferences. Per-request idle limits still apply.
        config.timeoutIntervalForResource = 1800
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpCookieAcceptPolicy = .onlyFromMainDocumentDomain
        config.urlCache = nil
        session = URLSession(configuration: config, delegate: FixedOrigin(), delegateQueue: nil)
        self.readOnly = readOnly
    }
    deinit { session.invalidateAndCancel() }
    func clearSession() {
        let jar = session.configuration.httpCookieStorage
        for c in jar?.cookies(for: URL(string: origin + "/api/")!) ?? []
        where c.domain == URL(string: origin)?.host {
            jar?.deleteCookie(c)
        }
    }
    private func build(
        _ path: String, method: String, fields: V?, query: [String: String], key: String?, model: ModelKey?
    ) throws -> URLRequest {
        if readOnly && method != "GET" { throw Problem("校验只读，禁止写入。") }
        var parts = URLComponents(string: origin)!
        let segments = path.components(separatedBy: "/")
        guard segments.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("\\") }) else {
            throw Problem("无效的操作地址。")
        }
        parts.path = "/api/" + path
        if !query.isEmpty {
            parts.queryItems = query.keys.sorted().map { URLQueryItem(name: $0, value: query[$0]) }
        }
        guard let url = parts.url else { throw Problem("地址不正确。") }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.mainDocumentURL = URL(string: origin)
        if path == "reminders/unsubscribe" { req.httpShouldHandleCookies = false }
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if method != "GET" { req.setValue(origin, forHTTPHeaderField: "Origin") }
        if let fields {
            req.httpBody = fields.encoded
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if let key { req.setValue(key, forHTTPHeaderField: "Idempotency-Key") }
        if path.hasPrefix("advisor/desktop/") ||
            (["advisor/chat", "advisor/confirm"].contains(path) && fields?.desktopToken.present == true)
        {
            req.setValue("1", forHTTPHeaderField: "X-Leap-Desktop")
        }
        if let model, ["advisor/chat", "advisor/confirm", "advisor/key/check", "advisor/desktop/ask"].contains(path),
            ["siliconflow", "deepseek"].contains(model.provider)
        {
            req.setValue("Bearer " + model.secret, forHTTPHeaderField: "Authorization")
            req.setValue(model.provider, forHTTPHeaderField: "X-Model-Provider")
        }
        return req
    }
    private func check(_ response: URLResponse, data: Data) throws -> HTTPURLResponse {
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if (200...299).contains(http.statusCode) { return http }
        let value = (try? V.data(data)) ?? .null
        let reason: String
        switch http.statusCode {
        case 400, 422: reason = "请检查填写的内容。"
        case 401: reason = "登录已过期，请重新登录。"
        case 403: reason = "当前账号没有此项权限。"
        case 404: reason = "找不到这条记录，请刷新。"
        case 409: reason = "其他设备更新了这条记录。请核对后再保存。"
        case 413: reason = "文件过大，请缩小文件后再上传。"
        case 429: reason = "操作过于频繁或已达用量上限，请稍后再试。"
        default: reason = "服务暂时未响应，请稍后再试。"
        }
        let text = value.detail.message.or(value.message.or(value.detail.or(reason)))
        throw Problem(text, http.statusCode, value)
    }
    func page(_ path: String, _ query: [String: String] = [:]) async throws -> (V, Int) {
        let req = try build(path, method: "GET", fields: nil, query: query, key: nil, model: nil)
        let (data, response) = try await session.data(for: req)
        let http = try check(response, data: data)
        let v = try V.data(data)
        return (v, Int(http.value(forHTTPHeaderField: "x-total-count") ?? "") ?? v.list.count)
    }
    func get(_ path: String, _ query: [String: String] = [:]) async throws -> V {
        try await page(path, query).0
    }
    @discardableResult func send(
        _ path: String, _ method: String = "POST", _ fields: V? = nil,
        query: [String: String] = [:], key: String? = nil, model: ModelKey? = nil
    ) async throws -> V {
        try await response(path, method, fields, query: query, key: key, model: model).0
    }
    func response(
        _ path: String, _ method: String, _ fields: V?, query: [String: String] = [:],
        key: String? = nil, model: ModelKey? = nil
    ) async throws -> (V, Int) {
        let req = try build(path, method: method, fields: fields, query: query, key: key, model: model)
        let (data, response) = try await session.data(for: req)
        let http = try check(response, data: data)
        let value: V = data.isEmpty ? .null : try V.data(data)
        return (value, http.statusCode)
    }
    func upload(
        _ part: Part, title: String? = nil, task: String? = nil, version: String? = nil
    ) async throws -> V {
        let path = version.map { "documents/" + $0 + "/versions" } ?? "documents"
        var req = try build(path, method: "POST", fields: nil, query: [:], key: nil, model: nil)
        var body = Data()
        let sep = "Upload-" + UUID().uuidString
        func put(_ s: String) { body.append(contentsOf: s.utf8) }
        for (k, v) in [("title", title), ("task_id", task)] {
            if let v, !v.trim.isEmpty {
                put("--\(sep)\r\nContent-Disposition: form-data; name=\"\(k)\"\r\n\r\n\(v)\r\n")
            }
        }
        let name = part.filename.components(separatedBy: CharacterSet(charactersIn: "\"\r\n\\")).joined(
            separator: "_")
        put(
            "--\(sep)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(name)\"\r\nContent-Type: \(part.mime)\r\n\r\n"
        )
        body.append(part.bytes)
        put("\r\n--\(sep)--\r\n")
        req.setValue("multipart/form-data; boundary=" + sep, forHTTPHeaderField: "Content-Type")
        let (data, res) = try await session.upload(for: req, from: body)
        _ = try check(res, data: data)
        return try V.data(data)
    }
    func download(_ id: String, version: Int) async throws -> Data {
        let req = try build(
            "documents/\(id)/versions/\(version)/file", method: "GET", fields: nil, query: [:], key: nil,
            model: nil)
        let (data, res) = try await session.data(for: req)
        _ = try check(res, data: data)
        guard !data.isEmpty else { throw Problem("没有下载到文件。") }
        return data
    }
    func chat(_ body: V, model: ModelKey?, process: @MainActor (V) async throws -> Void) async throws {
        var req = try build(
            body.approved.present ? "advisor/confirm" : "advisor/chat", method: "POST", fields: body,
            query: [:], key: nil, model: model)
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        req.timeoutInterval = body.desktopModel == "codex" ? 220 : 160
        let (bytes, response) = try await session.bytes(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            var error = Data()
            for try await b in bytes {
                error.append(b)
                if error.count > 16000 { break }
            }
            _ = try check(response, data: error)
            return
        }
        for try await line in bytes.lines where line.hasPrefix("data:") {
            try Task.checkCancellation()
            let event = try V.data(Data(line.dropFirst(5).utf8))
            try await process(event)
            if event.type.s == "done" { return }
        }
        throw Problem("连接中断，回复可能不完整。")
    }
}
