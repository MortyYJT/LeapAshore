import Foundation
import ScreenCaptureKit

enum SkydiveEvent: Equatable {
    case progress(String), question(String), paused(String), failed(String), completed(String, report: String)
}

@MainActor final class SkydiveEngine {
    private let dataFolder: URL?
    private let resources: URL?
    init() {
        dataFolder = nil
        resources = Bundle.main.resourceURL
    }
    #if DEBUG
    init(testResources: URL, testFolder: URL) {
        dataFolder = testFolder
        resources = testResources
    }
    #endif
    private var live: SkydiveRun?
    private var work: Task<Void, Never>?
    private var recovering: (String, String)?
    private var outstanding = false
    var uncertain: Bool { (live?.record.pending ?? outstanding) || recovering != nil }

    func recovery(owner: String) throws -> (taskID: String, instruction: String, uncertain: Bool)? {
        guard let item = try SkydiveJournal(folder: dataFolder).latest(owner: owner) else { return nil }
        return (item.id, item.instruction, item.pending)
    }
    func observationOnly(taskID: String, owner: String) throws -> Bool {
        guard let record = try SkydiveJournal(folder: dataFolder).load(id: taskID, owner: owner),
              record.id == taskID, record.owner == owner else {
            throw Problem("无法核实原任务权限。")
        }
        return record.observeOnly
    }
    @discardableResult
    func beginRecovery(taskID: String, owner: String, delegated: Bool = false) throws -> String {
        guard live == nil, let item = try SkydiveJournal(folder: dataFolder).load(id: taskID, owner: owner),
              item.owner == owner, item.id == taskID, item.delegated == delegated else {
            throw Problem("未找到原机执行记录。请本人核实，不能根据摘要重做。")
        }
        recovering = (item.id, item.owner)
        outstanding = item.pending
        return item.instruction
    }
    func discardRecovery(taskID: String, owner: String) throws {
        try SkydiveJournal(folder: dataFolder).remove(id: taskID, owner: owner)
        if recovering?.0 == taskID, recovering?.1 == owner { recovering = nil }
        if live == nil { outstanding = false }
    }
    func stop() {
        if let live {
            outstanding = live.record.pending
            live.stop()
        }
        live = nil
        work?.cancel()
        work = nil
    }
    func start(
        taskID: String, owner: String, delegated: Bool = false, window: SCWindow, model: String, apiKey: String,
        instruction: String, observeOnly: Bool = false, reviewHandoff: Bool = false,
        authorized: @escaping @MainActor () -> Bool,
        receive: @escaping @MainActor (SkydiveEvent) -> Void
    ) throws {
        guard live == nil, !taskID.isEmpty, !instruction.trim.isEmpty, authorized() else {
            throw Problem("当前任务没有有效授权。")
        }
        guard model == "codex" ? apiKey.isEmpty : (["gpt-5.4-mini", "gpt-5.4"].contains(model) && !apiKey.trim.isEmpty)
        else { throw Problem("请先选择已登录的 ChatGPT 订阅或配置个人视觉 API。") }
        let journal = try SkydiveJournal(folder: dataFolder)
        try journal.acquireControl()
        let old = try journal.load(id: taskID, owner: owner)
        let recoveringHere = recovering?.0 == taskID && recovering?.1 == owner
        if recoveringHere && old == nil { throw Problem("原机记录已丢失，不能自动重做。") }
        var item = old ?? SkydiveRecord(id: taskID, owner: owner, delegated: delegated, instruction: instruction,
                                        observeOnly: observeOnly)
        guard item.id == taskID, item.owner == owner, item.delegated == delegated, item.observeOnly == observeOnly else {
            throw Problem("任务来源或权限已经改变，请重新核实。")
        }
        item.instruction = instruction
        let run = try SkydiveRun(item: item, window: window, journal: journal, resources: resources,
                                 recovering: recoveringHere || item.pending, reviewHandoff: reviewHandoff,
                                 authorized: authorized, notify: receive)
        try journal.save(item)
        if !recoveringHere { recovering = nil }
        outstanding = item.pending
        live = run
        work = Task { [weak self] in
            let end: SkydiveEvent
            do {
                end = try await run.execute(model: model, key: apiKey)
            } catch {
                end = run.record.pending
                    ? .paused("已发出填写请求，结果待核实。不会重做。")
                    : .paused((error as? Problem)?.message ?? "本机执行中断，请检查窗口和系统权限。")
            }
            guard let self, self.live === run, !Task.isCancelled else { return }
            self.outstanding = run.record.pending
            if run.reviewed { self.recovering = nil }
            self.live = nil
            self.work = nil
            run.stop()
            receive(end)
        }
    }
}

@MainActor private final class SkydiveRun {
    private let id = UUID().uuidString
    private let target: SkydiveTarget
    private let journal: SkydiveJournal
    private let recovering: Bool
    private let reviewHandoff: Bool
    private var readOnly: Bool { recovering || record.observeOnly || reviewHandoff }
    private let resources: URL?
    private(set) var reviewed = false
    private let authorized: @MainActor () -> Bool
    private let notify: @MainActor (SkydiveEvent) -> Void
    private var runtime: SkydiveProcess?
    private var vision: SkydiveProcess?
    private var cancelled = false
    private(set) var record: SkydiveRecord

    init(item: SkydiveRecord, window: SCWindow, journal: SkydiveJournal, resources: URL?, recovering: Bool,
         reviewHandoff: Bool,
         authorized: @escaping @MainActor () -> Bool, notify: @escaping @MainActor (SkydiveEvent) -> Void) throws {
        self.record = item
        self.target = try SkydiveTarget(window)
        self.journal = journal
        self.resources = resources
        self.recovering = recovering
        self.reviewHandoff = reviewHandoff
        self.authorized = authorized
        self.notify = notify
    }
    func stop() {
        cancelled = true
        vision?.stop()
        runtime?.stop()
        target.release()
        journal.releaseControl()
    }
    private func validate() throws {
        try Task.checkCancellation()
        guard !cancelled, authorized() else { throw Problem("本次授权已暂停，请回到原任务确认。") }
    }
    func execute(model: String, key: String) async throws -> SkydiveEvent {
        try validate()
        if record.pending && (record.windowID != target.windowID || record.processID != target.pid) {
            return .paused("请重选上次填写的原窗口，未重复操作。")
        }
        if model == "codex" {
            notify(.progress("正在检查本机 ChatGPT 订阅…"))
            try await SkydiveCodex.check()
        }
        try validate()
        try await target.activate()
        try validate()
        if record.pending {
            let observed = try target.inspectFocused()
            guard try record.verify(window: target.windowID, pid: target.pid, field: observed.id, value: observed.value) else {
                return .paused("现场与上次写入记录不一致。请本人核实，未重复填写。")
            }
            try journal.save(record)
            reviewed = true
            return .paused("已回读上次填写的值，未重复操作。请确认后续任务。")
        }
        guard let base = resources?.appendingPathComponent("SkydiveRuntime") else {
            throw Problem("缺少随包运行时，请重新安装。")
        }
        let pipe = try SkydiveProcess()
        runtime = pipe
        notify(.progress(readOnly ? "正在只读核实当前窗口…" : "正在启动 MiniSkydive…"))
        try pipe.start(base.appendingPathComponent("bin/python3"),
                       arguments: ["-I", "-B", "-u", base.appendingPathComponent("bridge.py").path])
        pipe.deadline(25)
        var wire = SkydiveProtocol(run: id)
        var frame: SkydiveFrame?
        for try await event in pipe.lines {
            try validate()
            if !wire.ready {
                try wire.handshake(event)
                try await pipe.send(["type": "start", "protocol": 1, "run_id": V(id), "goal": V(record.instruction),
                                     "model": V(model), "api_key": V(key), "read_only": V(readOnly)])
                pipe.deadline(115)
                continue
            }
            if event.type == "result" {
                guard event.run_id == V(id) else { throw Problem("任务标识不符，已停止。") }
                let message = String(event.message.s.trim.prefix(1000))
                switch event.status.s {
                case "completed":
                    guard wire.canFinish, let frame, !record.pending, !message.isEmpty else {
                        return .paused("尚无操作后的新画面，结果待核实。")
                    }
                    try await target.verifyCurrentView(frame)
                    try validate()
                    if recovering {
                        reviewed = true
                        return .paused("现场核对 · \(message)\n未进行写入。请确认是否继续。")
                    }
                    if reviewHandoff {
                        return .completed(message, report: "本人接管后，视觉模型已在原 Mac 核对窗口显示的结果。未代为提交、签署或付款。")
                    }
                    let report = record.verifiedCount > 0
                        ? "原 Mac 已回读 \(record.verifiedCount) 次文本填写，视觉模型已复查。未代为提交、签署或付款。"
                        : "视觉模型已在原 Mac 核对目标。没有自动填写，具体内容保留在本机。"
                    return .completed(message, report: report)
                case "question":
                    if recovering && wire.canFinish { reviewed = true }
                    return .question(message)
                case "failed": return .failed(message)
                default: return .paused(message.isEmpty ? "已暂停，等待核实。" : message)
                }
            }
            guard pipe.running else { throw Problem("本机运行时已退出。") }
            let request = try wire.request(event)
            var reply: V = ["run_id": V(id), "id": V(request)]
            pipe.deadline(115)
            switch event.type.s {
            case "capture":
                notify(.progress("正在观察所选窗口…"))
                let fresh = try await target.capture()
                try validate()
                try target.validate(fresh)
                guard pipe.running else { throw Problem("本机运行时已退出。") }
                frame = fresh
                reply.type = "frame"
                reply.jpeg = V(fresh.jpeg.base64EncodedString())
                reply.width = V(fresh.width)
                reply.height = V(fresh.height)
                notify(.progress("正在分析所选窗口…"))
            case "vision":
                guard model == "codex", let frame, !event.prompt.s.trim.isEmpty else {
                    throw Problem("视觉请求与当前配置不符。")
                }
                try target.validate(frame)
                let cli = try SkydiveProcess()
                vision = cli
                defer { cli.stop(); vision = nil }
                let text = try await SkydiveCodex.predict(cli, jpeg: frame.jpeg, prompt: event.prompt.s)
                try validate()
                try target.validate(frame)
                reply.type = "prediction"
                reply["text"] = V(text)
            case "action":
                guard !readOnly, let current = frame else {
                    return .paused("核对时没有执行新动作。请本人查看现场并确认后续操作。")
                }
                let action = try SkydiveAction(event, in: current.bounds)
                try await target.verifyCurrentView(current)
                try validate()
                guard pipe.running else { throw Problem("运行时已断开，未继续操作。") }
                switch action {
                case .focus(let point):
                    try target.focus(at: point)
                    notify(.progress("已定位到普通文本框。"))
                case .scroll(let pixels):
                    try target.scroll(pixels)
                case .fill(let value):
                    let field = try target.prepareFill()
                    let identity = try target.identity(of: field)
                    record.prepare(run: id, action: request, window: target.windowID, pid: target.pid,
                                   field: identity, value: value)
                    try journal.save(record)
                    try validate()
                    try target.validate(current)
                    guard pipe.running else { throw Problem("运行时已断开。") }
                    let observed = try target.fill(value, in: field)
                    guard try record.verify(window: target.windowID, pid: target.pid,
                                            field: target.identity(of: field), value: observed) else {
                        return .paused("已发出填写请求，回读不一致。请本人核实。")
                    }
                    try journal.save(record)
                    notify(.progress("已回读填写内容，正在复查。"))
                }
                frame = nil
                reply.type = "ack"
                reply.ok = true
            default: throw Problem("遇到未知请求。")
            }
            try validate()
            try await pipe.send(reply)
        }
        throw Problem("运行时未返回最终结果，请核实当前窗口。")
    }
}
