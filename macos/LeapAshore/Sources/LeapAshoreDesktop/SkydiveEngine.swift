import Foundation
import AppKit

enum SkydiveEvent: Equatable {
    case progress(String), configure(String), question(String), paused(String), failed(String), completed(String, report: String)
}

/// Optional, separate summary from the review pass. The local narrative and the
/// transcription never become an advisor receipt. Drop structured values and links.
enum SkydiveFinding {
    static func summary(_ text: String) -> String {
        let line = text.trim
        guard (2...60).contains(line.unicodeScalars.count),
              line.unicodeScalars.allSatisfy({ (0x4E00...0x9FFF).contains($0.value) ||
                  "，。、“”（）".unicodeScalars.contains($0) }) else { return "" }
        return line
    }
}

/// This in-process witness survives a pause even if the journal file disappears.
struct SkydivePendingWrite {
    let owner: String
    let taskID: String
    let actionID: String

    init?(_ item: SkydiveRecord) {
        guard item.pending, let action = item.actionID else { return nil }
        owner = item.owner
        taskID = item.id
        actionID = action
    }

    func requireRecord(_ record: SkydiveRecord?, task: String, owner: String) throws {
        guard task == taskID && owner == self.owner else { return }
        guard let record, record.pending, record.owner == owner,
              record.id == task, record.actionID == actionID else {
            throw Problem("上一步操作的本机记录已变化，请本人核实。不会重新填写。")
        }
    }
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
    private let subscription = SkydiveSubscription()
    func prewarm() { subscription.prewarm() }
    func disconnect() { subscription.disconnect() }

    private var live: SkydiveRun?
    private var work: Task<Void, Never>?
    private var recovering: (String, String)?
    private var outstanding: SkydivePendingWrite?
    private(set) var recoveredInstructions = [String]()
    private(set) var recoveredUnstarted = false
    var isolatedJournal: Bool { dataFolder != nil }

    func reserve(taskID: String, owner: String, instruction: String, observeOnly: Bool) throws {
        let db = try SkydiveJournal(folder: dataFolder)
        try db.acquireControl()
        if let old = try db.load(id: taskID, owner: owner) {
            guard old.delegated, old.awaitingLaunch == true, old.instruction == instruction,
                  old.observeOnly == observeOnly else { throw Problem("请回到原任务核对进度。") }
            return
        }
        var record = SkydiveRecord(id: taskID, owner: owner, delegated: true, instruction: instruction,
                                   observeOnly: observeOnly)
        record.awaitingLaunch = true
        record.authorizedInstructions = [instruction]
        try db.save(record)
    }
    var uncertain: Bool { (live?.record.pending ?? (outstanding != nil)) || recovering != nil }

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
        recoveredInstructions = item.authorizedInstructions ?? []
        recoveredUnstarted = item.awaitingLaunch == true && !item.pending && item.actionID == nil
        recovering = recoveredUnstarted ? nil : (item.id, item.owner)
        outstanding = SkydivePendingWrite(item)
        return item.instruction
    }
    func discardRecovery(taskID: String, owner: String) throws {
        try SkydiveJournal(folder: dataFolder).remove(id: taskID, owner: owner)
        if recovering?.0 == taskID, recovering?.1 == owner { recovering = nil }
        if outstanding?.owner == owner && outstanding?.taskID == taskID { outstanding = nil }
    }
    func stop() {
        if let live {
            outstanding = SkydivePendingWrite(live.record)
            live.stop()
        }
        live = nil
        work?.cancel()
        work = nil
    }
    func start(
        taskID: String, owner: String, delegated: Bool = false, model: String, apiKey: String,
        instruction: String, authorizedInstructions: [String] = [], observeOnly: Bool = false, reviewHandoff: Bool = false, verifyFirst: Bool = false,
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
        try outstanding?.requireRecord(old, task: taskID, owner: owner)
        let recoveringHere = verifyFirst || (recovering?.0 == taskID && recovering?.1 == owner)
        if recoveringHere && old == nil { throw Problem("原机记录已丢失，不能自动重做。") }
        var item = old ?? SkydiveRecord(id: taskID, owner: owner, delegated: delegated, instruction: instruction,
                                        observeOnly: observeOnly)
        guard item.id == taskID, item.owner == owner, item.delegated == delegated, item.observeOnly == observeOnly else {
            throw Problem("任务来源或权限已经改变，请重新核实。")
        }
        item.awaitingLaunch = false
        item.instruction = instruction
        item.authorizedInstructions = authorizedInstructions
        let run = try SkydiveRun(item: item, journal: journal, resources: resources, subscription: subscription,
                                 recovering: recoveringHere || item.pending, reviewHandoff: reviewHandoff,
                                 authorized: authorized, notify: receive)
        try journal.save(item)
        recovering = recoveringHere ? (taskID, owner) : nil
        outstanding = SkydivePendingWrite(item)
        live = run
        work = Task { [weak self] in
            let end: SkydiveEvent
            do {
                end = try await run.execute(model: model, key: apiKey)
            } catch {
                end = run.record.pending
                    ? .paused("上一步结果待核实，不会重复操作。")
                    : .paused((error as? Problem)?.message ?? "本机执行中断，请检查系统权限。")
            }
            guard let self, self.live === run, !Task.isCancelled else { return }
            self.outstanding = SkydivePendingWrite(run.record)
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
    private let desktop = SkydiveDesktop()
    private var lastEditCenter: CGPoint?
    private let journal: SkydiveJournal
    private let recovering: Bool
    private let reviewHandoff: Bool
    private var readOnly: Bool { recovering || record.observeOnly || reviewHandoff || record.draftSave != nil }
    private let resources: URL?
    private(set) var reviewed = false
    private let authorized: @MainActor () -> Bool
    private let notify: @MainActor (SkydiveEvent) -> Void
    private var runtime: SkydiveProcess?
    private let subscription: SkydiveSubscription
    private var direct: Bool { !record.delegated && record.authorizedInstructions?.isEmpty == false }
    private var cancelled = false
    private(set) var record: SkydiveRecord

    init(item: SkydiveRecord, journal: SkydiveJournal, resources: URL?, subscription: SkydiveSubscription,
         recovering: Bool,
         reviewHandoff: Bool,
         authorized: @escaping @MainActor () -> Bool, notify: @escaping @MainActor (SkydiveEvent) -> Void) throws {
        self.subscription = subscription
        self.record = item
        self.journal = journal
        self.resources = resources
        self.recovering = recovering
        self.reviewHandoff = reviewHandoff
        self.authorized = authorized
        self.notify = notify
    }
    func stop() {
        cancelled = true
        subscription.release(run: id)
        runtime?.stop()
        desktop.release()
        journal.releaseControl()
    }
    private func validate() throws {
        try Task.checkCancellation()
        guard !cancelled, authorized() else { throw Problem("本次授权已暂停，请回到原任务确认。") }
    }
    private func observedGUI() throws {
        var updated = record
        updated.observedGUI()
        try journal.save(updated)
        record = updated
    }
    private func confirmBrowser(observedOnly: Bool = false) throws {
        var completed = record
        try completed.verifyBrowser(observedOnly: observedOnly)
        try journal.save(completed)
        record = completed
    }
    func execute(model: String, key: String) async throws -> SkydiveEvent {
        try validate()
        if record.pending && record.browserLaunch == .requested {
            // Only observe a possibly dispatched launch. Opening a second tab could
            // hide the result of the first one.
            guard SkydiveBrowser.hasBlankInput() else {
                return .paused("请核对浏览器和空白输入栏。")
            }
            try confirmBrowser(observedOnly: true)
            reviewed = true
            return .paused("已看到浏览器中的空白输入栏。")
        }
        if record.pending && record.draftSave != .requested && record.pendingGUI != true {
            let target = try await desktop.recover(windowID: record.windowID, pid: record.processID)
            try validate()
            let observed = try target.inspectFocused()
            guard try record.verify(window: target.windowID, pid: target.pid, field: observed.id, value: observed.value) else {
                return .paused("现场与上次写入记录不一致。请本人核实，未重复填写。")
            }
            try journal.save(record)
            reviewed = true
            return .paused("已回读上次填写的值，未重复操作。请确认后续任务。")
        }
        if model == "codex" {
            do { try await subscription.prepare(run: id) }
            catch is CancellationError { throw CancellationError() }
            catch { return .configure(error.localizedDescription) }
        }
        try validate()
        guard let base = resources?.appendingPathComponent("SkydiveRuntime") else {
            throw Problem("缺少随包运行时，请重新安装。")
        }
        let pipe = try SkydiveProcess()
        runtime = pipe
        notify(.progress(readOnly ? "正在核对桌面…" : "正在启动 MiniSkydive…"))
        try pipe.start(base.appendingPathComponent("bin/python3"),
                       arguments: ["-I", "-B", "-u", base.appendingPathComponent("bridge.py").path])
        pipe.deadline(25)
        var wire = SkydiveProtocol(run: id)
        var frame: SkydiveFrame?
        for try await event in pipe.lines {
            try validate()
            if !wire.ready {
                try wire.handshake(event)
                var goal = record.instruction
                if record.browserLaunch == .opened {
                    goal += "\n本次任务已打开默认浏览器。继续使用现有页面，不要重复打开。"
                } else if record.browserLaunch == .observed {
                    goal += "\n刚才的开页请求已中断，只能确认当前浏览器有空白输入栏。不要声称上次已新建标签，不要再次打开。"
                }
                if record.draftSave == .requested {
                    _ = try await desktop.recover(windowID: record.windowID, pid: record.processID)
                    try validate()
                    goal += "\n请只核实此前的草稿保存请求。看到明确的草稿保存反馈才能判断完成。不要再次保存。"
                }
                if record.pendingGUI == true {
                    goal += "\n上次编辑时用户已打断。只核对当前画面，不能重做。"
                }
                let sources = (record.authorizedInstructions ?? []).map { V($0) }
                try await pipe.send(["type": "start", "protocol": 1, "run_id": V(id), "goal": V(goal),
                                     "authorized_instructions": .array(sources), "desktop": V(direct),
                                     "verify_saved_draft": V(record.draftSave == .requested),
                                     "model": V(model), "api_key": V(key), "read_only": V(readOnly)])
                pipe.deadline(115)
                continue
            }
            if event.type == "result" {
                guard event.run_id == V(id) else { throw Problem("任务标识不符，已停止。") }
                let message = String(event.message.s.trim.prefix(1000))
                switch event.status.s {
                case "completed":
                    guard wire.canFinish, let frame, (!record.pending || record.draftSave == .requested || record.pendingGUI == true), !message.isEmpty else {
                        return .paused("尚无操作后的新画面，结果待核实。")
                    }
                    // Direct replies already follow the model's post-action frame.
                    // Unrelated activity on another display must not erase the answer.
                    if !direct || record.draftSave != nil || reviewHandoff {
                        let fieldPoint = record.draftSave == nil ? lastEditCenter : nil
                        try await desktop.verifyCurrentView(frame, around: fieldPoint)
                    } else {
                        try desktop.validate(frame)
                    }
                    try validate()
                    try desktop.verifyChanges()
                    if record.pendingGUI == true { try observedGUI() }
                    if record.draftSave == .requested {
                        guard event.draft_saved.flag else { return .paused("尚未核实保存结果，不会重新保存。") }
                        var confirmed = record
                        try confirmed.verifySave()
                        try journal.save(confirmed)
                        record = confirmed
                        reviewed = true
                    }
                    if recovering { reviewed = true }
                    if recovering && record.draftSave != .verified {
                        return .paused("现场核对 · \(message)\n未进行写入。请确认是否继续。")
                    }
                    let finding = SkydiveFinding.summary(event.brief.s)
                    if reviewHandoff {
                        return .completed(message, report: "本人接管后，已核对桌面显示的结果。" + finding)
                    }
                    if record.draftSave == .verified {
                        return .completed(message, report: "已核实草稿保存反馈，没有提交。" + finding)
                    }
                    if direct { return .completed(message, report: "") }
                    let report = record.verifiedCount > 0
                        ? "原 Mac 已回读 \(record.verifiedCount) 次文本填写，视觉模型已复查。未代为提交、签署或付款。"
                        : "已核对桌面，未自动填写。"
                    return .completed(message, report: report + finding)
                case "question":
                    if recovering && wire.canFinish && record.pendingGUI != true { reviewed = true }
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
                notify(.progress("正在看桌面…"))
                let fresh = try await desktop.capture()
                try validate()
                try desktop.validate(fresh)
                guard pipe.running else { throw Problem("本机运行时已退出。") }
                frame = fresh
                reply.type = "frame"
                reply.jpeg = V(fresh.jpeg.base64EncodedString())
                reply.width = V(fresh.width)
                reply.height = V(fresh.height)
                notify(.progress("正在判断下一步…"))
            case "vision":
                guard model == "codex", let frame, !event.prompt.s.trim.isEmpty else {
                    throw Problem("视觉请求与当前配置不符。")
                }
                try desktop.validate(frame)
                let text = try await subscription.predict(run: id, jpeg: frame.jpeg, prompt: event.prompt.s)
                try validate()
                try desktop.validate(frame)
                reply.type = "prediction"
                reply["text"] = V(text)
            case "action":
                guard !readOnly, let current = frame else {
                    return .paused("核对时没有执行新动作。请本人查看现场并确认后续操作。")
                }
                let action = try SkydiveAction(event, in: current.bounds, desktop: direct)
                var planned: SkydiveNative.Action?
                switch action {
                case .gui(let line, let effect):
                    planned = try await desktop.plan(line, effect: effect, in: current)
                case .openBrowser, .movePointer:
                    // Neither action presses a control from a previous image.
                    try desktop.validate(current)
                case .focus(let at), .scroll(_, let at), .saveDraft(let at, _, _):
                    try await desktop.verifyCurrentView(current, around: at)
                case .fill:
                    guard let target = desktop.selection else { throw Problem("还没定位到输入框。") }
                    try await target.activate()
                    try validate()
                    try await desktop.verifyCurrentView(current, around: target.selectionCenter)
                }
                try validate()
                guard pipe.running else { throw Problem("运行时已断开，未继续操作。") }
                if record.pendingGUI == true {
                    guard event.observed.flag else { throw Problem("上次编辑仍待核实。") }
                    try observedGUI()
                }
                switch action {
                case .gui(_, let effect):
                    guard let planned else { throw Problem("未定位到可操作的目标。") }
                    if effect == .edit {
                        try record.prepareGUI(run: id, action: request)
                        try journal.save(record)
                    }
                    try validate()
                    try await SkydiveNative.perform(planned)
                    try validate()
                case .openBrowser:
                    try record.prepareBrowser(run: id, action: request)
                    try journal.save(record)
                    try validate()
                    desktop.forgetSelection()
                    try await SkydiveBrowser.open()
                    try validate()
                    guard SkydiveBrowser.isFrontmost() else { return .paused("请核对浏览器是否打开。") }
                    try confirmBrowser()
                    notify(.progress("已打开浏览器。"))
                case .movePointer(let at):
                    try SkydiveBrowser.move(to: at)
                    notify(.progress("指针已移到目标位置。"))
                case .focus(let point):
                    try await desktop.focus(point, in: current)
                    notify(.progress("已定位到普通文本框。"))
                case .scroll(let pixels, let at):
                    try await desktop.scroll(pixels, at: at, in: current)
                case .saveDraft(let at, let label, let authorization):
                    let target = try await desktop.draftTarget(at: at, in: current)
                    try validate()
                    let button = try target.draftButton(at: at, label: label)
                    try desktop.verifyChanges()
                    try record.prepareSave(run: id, action: request, window: target.windowID, pid: target.pid,
                                           authorization: authorization)
                    try journal.save(record)
                    try validate()
                    try desktop.validate(current)
                    guard pipe.running else { throw Problem("运行时已断开。") }
                    try target.saveDraft(button, at: at, label: label)
                    notify(.progress("已请求保存草稿，正在核实。"))
                case .fill(let value):
                    guard let target = desktop.selection else { throw Problem("尚未定位输入框。") }
                    let field = try target.prepareFill()
                    if try target.readFocused() == value {
                        return .paused("该栏已经是指定内容，未重新填写。请先核实结果。")
                    }
                    let identity = try target.identity(of: field)
                    record.prepare(run: id, action: request, window: target.windowID, pid: target.pid,
                                   field: identity, value: value)
                    try journal.save(record)
                    try validate()
                    try desktop.validate(current)
                    guard pipe.running else { throw Problem("运行时已断开。") }
                    let center = target.selectionCenter
                    let observed = try target.fill(value, in: field)
                    guard try record.verify(window: target.windowID, pid: target.pid,
                                            field: target.identity(of: field), value: observed) else {
                        return .paused("已发出填写请求，回读不一致。请本人核实。")
                    }
                    try journal.save(record)
                    lastEditCenter = center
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
