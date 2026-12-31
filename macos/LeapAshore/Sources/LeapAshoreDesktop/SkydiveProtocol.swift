import Foundation

/// Each start owns a fresh process. A frame authorizes at most one UI operation.
struct SkydiveProtocol {
    static let revision = "534249bbfd4bccb3e56d906384c21806aca17037"
    let run: String
    private(set) var ready = false
    private var lastID = 0
    private var frameID: Int?
    var canFinish: Bool { frameID != nil }

    init(run: String) { self.run = run }

    mutating func handshake(_ event: V) throws {
        guard !ready, event.type == "ready", event["protocol"] == 1, event.upstream.s == Self.revision else {
            throw Problem("MiniSkydive 版本不匹配，请重新安装客户端。")
        }
        ready = true
    }

    mutating func request(_ event: V) throws -> Int {
        guard ready, event.run_id == V(run), event.id == V(lastID + 1) else {
            throw Problem("任务已切换或回执顺序异常，已停止。")
        }
        switch event.type.s {
        case "capture": frameID = lastID + 1
        case "action", "vision":
            guard let current = frameID, event.frame_id == V(current) else {
                throw Problem("画面已变化，已暂停。")
            }
            if event.type == "action" { frameID = nil }
        default: throw Problem("MiniSkydive 发出了无法识别的请求。")
        }
        lastID += 1
        return lastID
    }
}

enum SkydiveEffect: String {
    case navigation, selection, edit, pointer, scroll

    func allows(_ line: String) -> Bool {
        let parts = line.split(separator: " ", maxSplits: 1)
        guard parts.count == 2, !line.contains(where: \.isNewline), line.utf8.count <= 16_000 else { return false }
        switch parts[0] {
        case "open_app", "open_url": return self == .navigation
        case "scroll": return self == .scroll
        case "move": return self == .pointer
        case "type": return self == .edit
        case "press", "click", "double", "drag": return self == .navigation || self == .selection || self == .edit
        default: return false
        }
    }
}

enum SkydiveAction: Equatable {
    case gui(String, SkydiveEffect)
    case openBrowser
    case movePointer(CGPoint)
    case focus(CGPoint)
    case fill(String)
    case scroll(Int, CGPoint)
    case saveDraft(CGPoint, label: String, authorization: String)

    init(_ event: V, in window: CGRect, desktop: Bool = false) throws {
        let invalid = Problem("这一步超出可自动操作的范围，请接管核对。")
        let args = event.args
        guard window.width > 0, window.height > 0 else { throw invalid }
        switch event.verb.s {
        case "gui":
            guard desktop, args.obj.count == 2, case let .text(line) = args.line,
                  let effect = SkydiveEffect(rawValue: args.effect.s), effect.allows(line) else { throw invalid }
            self = .gui(line, effect)
        case "open_browser":
            guard args == .object([:]) else { throw invalid }
            self = .openBrowser
        case "move_pointer", "click":
            guard case let .number(x) = args.x, case let .number(y) = args.y,
                x.rounded() == x, y.rounded() == y,
                (0..<1000).contains(x), (0..<1000).contains(y), args.obj.count == 2
            else { throw invalid }
            let point = CGPoint(x: window.minX + window.width * x / 1000, y: window.minY + window.height * y / 1000)
            self = event.verb == "move_pointer" ? .movePointer(point) : .focus(point)
        case "save_draft":
            guard args.obj.count == 4, case let .number(x) = args.x, case let .number(y) = args.y,
                  (0..<1000).contains(x), (0..<1000).contains(y), x.rounded() == x, y.rounded() == y,
                  case let .text(label) = args.label, case let .text(authorization) = args.authorization,
                  [label, authorization].allSatisfy({ value in
                      !value.trim.isEmpty && value.unicodeScalars.count <= 240 &&
                          value.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil
                  }) else { throw invalid }
            let point = CGPoint(x: window.minX + window.width * x / 1000, y: window.minY + window.height * y / 1000)
            self = .saveDraft(point, label: label, authorization: authorization)
        case "type":
            guard case let .text(text) = args["text"], !text.trim.isEmpty, text.count <= 2000,
                text.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil, args.obj.count == 1
            else { throw invalid }
            self = .fill(text)
        case "scroll":
            guard case let .number(x) = args.x, case let .number(y) = args.y, (0..<1000).contains(x), (0..<1000).contains(y),
                  args.dy == V(args.dy.n), (-600...600).contains(args.dy.n), args.dy.n != 0, args.obj.count == 3 else {
                throw invalid
            }
            self = .scroll(args.dy.n, CGPoint(x: window.minX + window.width * x / 1000, y: window.minY + window.height * y / 1000))
        default: throw invalid
        }
    }
}
