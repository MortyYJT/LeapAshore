import Foundation
import JavaScriptCore

/// Lossless for LeapAshore wire values. Keep absent / null distinct from 0 or an empty answer.
@dynamicMemberLookup
enum V: Codable, Hashable, Sendable, ExpressibleByDictionaryLiteral, ExpressibleByArrayLiteral,
    ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByBooleanLiteral
{
    case null
    case bool(Bool)
    case number(Double)
    case text(String)
    case array([V])
    case object([String: V])
    init(_ s: String) { self = .text(s) }
    init(_ n: Int) { self = .number(Double(n)) }
    init(_ b: Bool) { self = .bool(b) }
    init(stringLiteral value: String) { self.init(value) }
    init(integerLiteral value: Int) { self.init(value) }
    init(booleanLiteral value: Bool) { self.init(value) }
    init(dictionaryLiteral elements: (String, V)...) {
        self = .object(Dictionary(elements, uniquingKeysWith: { _, b in b }))
    }
    init(arrayLiteral values: V...) { self = .array(values) }
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            self = .null
        } else if let s = try? c.decode(String.self) {
            self = .text(s)
        } else if let b = try? c.decode(Bool.self) {
            self = .bool(b)
        } else if let n = try? c.decode(Double.self) {
            self = .number(n)
        } else if let a = try? c.decode([V].self) {
            self = .array(a)
        } else {
            self = .object(try c.decode([String: V].self))
        }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .text(let s): try c.encode(s)
        case .number(let n): try c.encode(n)
        case .bool(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }
    var s: String {
        switch self {
        case .text(let s): return s
        case .number(let n): return n.rounded() == n ? String(format: "%.0f", n) : String(n)
        default: return ""
        }
    }
    var flag: Bool {
        if case .bool(let b) = self { return b }
        return false
    }
    var f: Double {
        if case .number(let v) = self { return v }
        return Double(s) ?? 0
    }
    var n: Int { Int(exactly: f.rounded(.towardZero)) ?? 0 }
    var list: [V] {
        if case .array(let a) = self { return a }
        return []
    }
    var obj: [String: V] {
        if case .object(let o) = self { return o }
        return [:]
    }
    var present: Bool {
        if case .null = self { return false }
        return true
    }
    var isList: Bool {
        if case .array = self { return true }
        return false
    }
    var encoded: Data { (try? JSONEncoder().encode(self)) ?? Data("null".utf8) }
    var json: String { String(decoding: encoded, as: UTF8.self) }
    func or(_ fallback: String) -> String { s.trim.isEmpty ? fallback : s }
    subscript(dynamicMember key: String) -> V {
        get { self[key] }
        set { self[key] = newValue }
    }
    subscript(_ k: String) -> V {
        get { obj[k] ?? .null }
        set {
            var o = obj
            o[k] = newValue
            self = .object(o)
        }
    }
    subscript(_ i: Int) -> V { list.indices.contains(i) ? list[i] : .null }
    func with(_ changes: [String: V]) -> V { .object(obj.merging(changes, uniquingKeysWith: { _, b in b })) }
    static func data(_ data: Data) throws -> V { try JSONDecoder().decode(V.self, from: data) }
    static func resource(_ name: String, _ folder: URL? = Bundle.main.resourceURL) -> V {
        guard let url = folder?.appendingPathComponent(name), let bytes = try? Data(contentsOf: url) else {
            return .null
        }
        return (try? Self.data(bytes)) ?? .null
    }
}

extension String {
    var trim: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var nullable: V { trim.isEmpty ? .null : V(trim) }
    var linkURL: URL? {
        guard let url = URL(string: self), ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
            url.host?.isEmpty == false, url.user == nil, url.password == nil
        else { return nil }
        return url
    }
    var shortDate: String {
        let parts = prefix(10).split(separator: "-")
        if parts.count == 3, let m = Int(parts[1]), let d = Int(parts[2]) { return "\(m) 月 \(d) 日" }
        return self
    }
    static var today: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Shanghai")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }
    var normalized: String {
        folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: Locale(identifier: "zh_CN"))
    }
}

struct Problem: LocalizedError {
    let message: String
    let status: Int
    let reply: V
    init(_ text: String, _ code: Int = 0, _ body: V = .null) {
        message = text
        status = code
        reply = body
    }
    var errorDescription: String? { message }
}

/// Only a bundled, local JSCore context runs the Web project's pure computation functions.
/// No fetch, DOM, filesystem or application objects are exported to this context.
@MainActor final class Rules {
    let folder: URL
    private let context: JSContext
    private let run: JSValue
    private(set) var issue: String?
    init(_ folder: URL) throws {
        self.folder = folder
        let code = try String(contentsOf: folder.appendingPathComponent("Rules.js"), encoding: .utf8)
        guard let c = JSContext() else { throw Problem("无法初始化本机计算。") }
        c.evaluateScript(code)
        guard c.exception == nil, let f = c.objectForKeyedSubscript("LeapRules")?.forProperty("run"),
            !f.isUndefined
        else { throw Problem("无法加载本机规则，请重新安装。") }
        context = c
        run = f
    }
    func apply(_ name: String, _ args: [V]) throws -> V {
        context.exception = nil
        guard let output = run.call(withArguments: [name, V.array(args).json])?.toString(),
            context.exception == nil,
            let result = try? V.data(Data(output.utf8)), !result.error.present, result.obj["data"] != nil
        else { throw Problem("无法计算 \(name)，请检查数据后重试。") }
        return result.data
    }
    func callAsFunction(_ name: String, _ args: V...) -> V {
        do { return try apply(name, args) } catch {
            issue = error.localizedDescription
            return .null
        }
    }
}
