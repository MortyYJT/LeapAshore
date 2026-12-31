import Foundation
import Observation

/// The device proof lives only in Keychain and in requests to the LeapAshore API.
/// A receipt, including one restored after a restart, cannot grant execution.
@MainActor @Observable final class DesktopHandoffs {
    private(set) var items = [V]()
    private(set) var outbox = [V]()
    private(set) var deciding = ""
    private(set) var subscription = false
    private var owner = ""
    private var keySlot: String { "desktop-device.\(API.site).\(owner)" }
    private var stateKey: String { "desktop-handoffs.\(owner)" }
    private var saved = [String: V]()
    private(set) var returnThread = ""
    private var generation = UUID()
    private var sending = Set<String>()
    private var registering = false
    private var questionIDs = [String: (String, V)]()
    #if DEBUG
        private var testDevice: V?
    #endif

    func clear() {
        #if DEBUG
            testDevice = nil
        #endif
        subscription = false
        questionIDs.removeAll()
        owner = ""
        items = []
        outbox = []
        saved = [:]
        returnThread = ""
        deciding = ""
        generation = UUID()
        sending.removeAll()
        registering = false
    }
    func restore(_ m: Workspace) {
        clear()
        guard m.signedIn, !m.account.id.s.isEmpty else { return }
        owner = m.account.id.s
        let preference = m.prefs.object(forKey: stateKey + ".subscription") as? Bool
        subscription = preference ?? false
        // Detect an owned, signed-in local subscription only for a new configuration.
        // A saved personal advisor key or explicit opt-out always wins.
        if !m.testing, preference == nil, !m.prefs.bool(forKey: "key." + m.owner) {
            m.skydive.settings.load(m)
            if m.skydive.settings.model == .codex {
                let session = m.sessionID
                Task { @MainActor [weak self, weak m] in
                    guard let self, let m, (try? await SkydiveCodex.check()) != nil,
                          valid(m, session), !m.advisor.running, !m.hasModelKey,
                          m.skydive.settings.model == .codex,
                          m.prefs.object(forKey: stateKey + ".subscription") == nil else { return }
                    subscription = true
                }
            }
        }
        if let data = m.prefs.data(forKey: stateKey), let store = try? V.data(data), store.owner == V(owner) {
            items = store.items.list
            outbox = store.outbox.list
            saved = store.saved.obj
            returnThread = store.returnThread.s
        }
    }
    func useSubscription(_ enabled: Bool, in m: Workspace) {
        guard !m.advisor.running, !m.skydive.busy, !owner.isEmpty, owner == m.account.id.s else { return }
        subscription = enabled
        m.prefs.set(enabled, forKey: stateKey + ".subscription")
    }
    func deleteAccount(_ m: Workspace) {
        guard !owner.isEmpty, owner == m.account.id.s else { return }
        m.prefs.removeObject(forKey: stateKey)
        m.prefs.removeObject(forKey: stateKey + ".subscription")
        if !m.testing {
            _ = KeyStore.remove(keySlot)
            try? SkydiveJournal().removeAll(owner: owner)
        }
        clear()
    }

    private func store(_ m: Workspace) {
        guard !owner.isEmpty, m.account.id.s == owner else { return }
        let value: V = ["owner": V(owner), "items": .array(items), "outbox": .array(outbox),
                        "saved": .object(saved), "returnThread": V(returnThread)]
        m.prefs.set(value.encoded, forKey: stateKey)
    }
    private func valid(_ m: Workspace, _ session: UUID) -> Bool {
        !Task.isCancelled && m.sessionID == session && m.account.id.s == owner && !owner.isEmpty && m.signedIn
    }
    func token(_ m: Workspace, register: Bool) async throws -> V {
        let session = m.sessionID
        guard valid(m, session) else { throw Problem("请先在原 Mac 登录。") }
        #if DEBUG
            // The disposable API's device proof must never enter the user's Keychain.
            if m.testing && m.api.isolated {
                if let testDevice { return testDevice }
                guard register else { throw Problem("尚未登记临时设备。") }
                let device = try await m.api.send("advisor/desktop/device", "POST", ["accountId": V(owner)])
                guard valid(m, session), device.desktopToken.s.count >= 32 else { throw Problem("登记失败。") }
                testDevice = device.desktopToken
                return device.desktopToken
            }
        #endif
        guard !m.testing else { throw Problem("请先在原 Mac 登录。") }
        let slot = keySlot
        if let proof = try storedDevice(slot) {
            guard valid(m, session), slot == keySlot else { throw CancellationError() }
            return proof
        }
        guard register, valid(m, session), slot == keySlot,
              !items.contains(where: { $0.status == "awaiting_result" }), outbox.isEmpty
        else { throw Problem("未找到原机身份。请先在原 Mac 核实尚未回传的任务。") }
        guard !registering else { throw Problem("正在登记本机，请稍后再试。") }
        registering = true
        defer { if m.sessionID == session { registering = false } }
        let device = try await m.api.send("advisor/desktop/device", "POST", ["accountId": V(owner)])
        guard valid(m, session), slot == keySlot else { throw CancellationError() }
        let entry = try KeyStore.addDevice(device.desktopToken.s, owner: slot)
        guard valid(m, session), slot == keySlot else { throw CancellationError() }
        return try Self.proof(entry)
    }
    private func storedDevice(_ slot: String) throws -> V? {
        guard let entry = try KeyStore.readIfPresent(slot) else { return nil }
        return try Self.proof(entry)
    }
    private static func proof(_ entry: ModelKey) throws -> V {
        guard entry.provider == "desktop-device", (32...128).contains(entry.secret.utf8.count) else {
            throw Problem("无法核实原机身份，未覆盖现有设备记录。")
        }
        return V(entry.secret)
    }
    func refresh(_ m: Workspace) async throws {
        guard !m.testing, !owner.isEmpty else { return }
        let session = m.sessionID
        let version = generation
        guard valid(m, session), let proof = try storedDevice(keySlot), valid(m, session) else { return }
        var tracked = Set<String>()
        let known = (items + outbox).compactMap { item -> V? in
            guard !item.conversationId.s.isEmpty, tracked.insert(item.conversationId.s).inserted else { return nil }
            return item.conversationId
        }
        var response = V.null
        var removed = [V]()
        for start in stride(from: 0, to: max(1, known.count), by: 100) {
            let batch = Array(known.dropFirst(start).prefix(100))
            response = try await m.api.send("advisor/desktop/restore", "POST",
                                            ["desktopToken": proof, "knownConversations": .array(batch)])
            guard valid(m, session), response.accountId == V(owner), version == generation,
                  response.items.isList else { return }
            removed += response.removedConversations.list.filter { batch.contains($0) }
        }
        response.removedConversations = .array(removed)
        applyRefresh(m, response: response, known: tracked)
    }

    func applyRefresh(_ m: Workspace, response: V, known: Set<String>) {
        guard !owner.isEmpty, owner == m.account.id.s, response.accountId == V(owner), response.items.isList else { return }
        let chat = m.advisor
        let previous = items
        items = response.items.list
        let removed = Set(response.removedConversations.list.map(\.s)).intersection(known)
        for thread in removed where !hasCard(thread) {
            forget(m, thread: thread, prior: previous)
        }
        if !chat.running, previous.contains(where: { $0.conversationId.s == chat.thread && $0.status == "proposed" &&
            receipt($0.delegationId.s) == nil }) {
            chat.turns = chat.turns.map { turn in
                guard turn.blocks.list.contains(where: { $0.kind == "desktop" && $0.state == "pending" }) else { return turn }
                return m.rules("voidPending", turn)
            }
            chat.save(m)
        }
        let keep = Set(items.map { $0.conversationId.s } + [returnThread])
        saved = saved.filter { keep.contains($0.key) }
        for item in items where item.status == "result_received" {
            outbox.removeAll { $0.delegationId == item.delegationId && $0.conversationId == item.conversationId }
        }
        store(m)
    }
    /// Called only after a confirmed server deletion. The server cannot remove a
    /// conversation while a result is due, even if its HTTP receipt was lost.
    private func forget(_ m: Workspace, thread: String, prior: [V] = []) {
        guard !thread.isEmpty, !waiting(thread), owner == m.account.id.s else { return }
        let tasks = (items + prior + outbox).filter { $0.conversationId == V(thread) }
        m.skydive.conversationDeleted(m, thread: thread, tasks: Set(tasks.map { $0.delegationId.s }))
        outbox.removeAll { $0.conversationId == V(thread) }
        items.removeAll { $0.conversationId == V(thread) }
        saved.removeValue(forKey: thread)
        if returnThread == thread { returnThread = "" }
        if m.advisor.thread == thread {
            m.advisor.discard(m)
            m.advisor.reset(keepDesktop: true)
            m.skydive.threadChanged(m)
        }
        generation = UUID()
        store(m)
    }
    func canDelete(_ m: Workspace, thread: String) -> Bool {
        !thread.isEmpty && owner == m.account.id.s && m.signedIn && m.advisor.thread == thread
            && !m.advisor.running && deciding.isEmpty && hasCard(thread) && !waiting(thread)
            && !outbox.contains(where: { $0.conversationId == V(thread) })
            && !(m.skydive.busy && m.skydive.job?.thread == thread)
    }
    func deleteConversation(_ m: Workspace, thread: String) async throws {
        guard canDelete(m, thread: thread) else { throw Problem("请先核实原会话和所有待回传的委派。") }
        let session = m.sessionID
        deciding = thread
        defer { if session == m.sessionID { deciding = "" } }
        let result = try await m.api.send("advisor/conversations/" + thread, "DELETE", query: ["accountId": owner])
        guard valid(m, session), m.advisor.thread == thread, result.deleted == 1 || result.deleted == 0 else {
            throw Problem("未能核实原对话的删除结果，请刷新。")
        }
        forget(m, thread: thread)
    }
    func receipt(_ id: String) -> V? { items.first { $0.delegationId.s == id } }
    func waiting(_ thread: String) -> Bool {
        items.contains { $0.conversationId == V(thread) && $0.status == "awaiting_result" }
    }
    func hasCard(_ thread: String) -> Bool { items.contains { $0.conversationId == V(thread) } }
    func observeProposal(_ m: Workspace) {
        let chat = m.advisor
        guard !owner.isEmpty, owner == m.account.id.s,
              let card = chat.turns.last?.blocks.list.last(where: { $0.kind == "desktop" && $0.state == "pending" }),
              card.type == "confirm", !card.id.s.isEmpty, !card.stepId.s.isEmpty, !card.summary.s.trim.isEmpty,
              receipt(card.id.s) == nil else { return }
        record(m, ["conversationId": V(chat.thread), "delegationId": card.id, "stepId": card.stepId,
                   "summary": card.summary, "status": "proposed"])
    }
    func supersedeProposal(_ m: Workspace) {
        guard !owner.isEmpty, m.account.id.s == owner else { return }
        let thread = m.advisor.thread
        items.removeAll { $0.conversationId == V(thread) && $0.status == "proposed" }
        if !hasCard(thread) { saved.removeValue(forKey: thread) }
        generation = UUID()
        store(m)
    }
    func snapshot(_ m: Workspace, keepReturn: Bool = false) {
        let chat = m.advisor
        guard m.account.id.s == owner, !owner.isEmpty else { return }
        if !hasCard(chat.thread) {
            guard keepReturn, !chat.turns.isEmpty || !chat.composer.trim.isEmpty else { return }
            if !returnThread.isEmpty && !hasCard(returnThread) { saved.removeValue(forKey: returnThread) }
            returnThread = chat.thread
        }
        let history = m.rules("serialize", V(m.owner), V(chat.thread), .array(chat.turns))
        saved[chat.thread] = ["history": history, "draft": V(chat.composer)]
        store(m)
    }

    func select(_ m: Workspace, item: V) {
        let chat = m.advisor
        guard !chat.running, deciding.isEmpty, owner == m.account.id.s,
              let current = receipt(item.delegationId.s), current == item else { return }
        switchThread(m, to: item.conversationId.s)
    }

    func returnToConversation(_ m: Workspace) {
        guard !returnThread.isEmpty, owner == m.account.id.s, !m.advisor.running, deciding.isEmpty,
              saved[returnThread] != nil else { return }
        switchThread(m, to: returnThread)
    }
    private func switchThread(_ m: Workspace, to target: String) {
        let chat = m.advisor
        if chat.thread != target {
            snapshot(m, keepReturn: true)
            chat.reset(keepDesktop: true)
            chat.thread = target
            if let history = saved[target] {
                let restored = m.rules("restore", history.history, V(m.owner))
                if restored.conversationId == V(target) {
                    chat.turns = restored.turns.list
                    chat.composer = history.draft.s
                }
            }
            m.skydive.threadChanged(m)
            chat.save(m)
        }
        m.navigate(.advisor)
    }

    /// When local history is unavailable, expose only the server-issued proposal for this thread.
    /// The original device still has to press Start, and the server consumes the proposal once.
    func missingCard(_ chat: AdvisorState) -> V? {
        guard let item = items.first(where: { $0.conversationId.s == chat.thread }),
              !chat.turns.contains(where: { turn in turn.blocks.list.contains {
                  $0.kind == "desktop" && $0.id == item.delegationId
              } }) else { return nil }
        return ["type": "confirm", "kind": "desktop", "id": item.delegationId,
                "stepId": item.stepId, "summary": item.summary,
                "state": item.status == "proposed" ? "pending" : "gone"]
    }

    private func record(_ m: Workspace, _ item: V) {
        generation = UUID()
        items.removeAll { $0.delegationId == item.delegationId }
        if item.status != "declined" { items.insert(item, at: 0) }
        store(m)
    }

    func decide(_ m: Workspace, card: V, start: Bool, edit: Bool = false) async {
        let chat = m.advisor
        let session = m.sessionID
        let thread = chat.thread
        guard valid(m, session), !chat.running, deciding.isEmpty, card.kind == "desktop",
              card.state == "pending", !card.id.s.isEmpty,
              chat.turns.last?.blocks.list.contains(card) == true || missingCard(chat) == card,
              !start || m.route == .advisor,
              !start || m.skydive.readyForDelegation else { return }
        deciding = card.id.s
        if start { m.skydive.prepare(m) }
        let model = m.skydive.settings.model
        let observeOnly = m.skydive.cardObserveOnly
        defer { if m.sessionID == session { deciding = "" } }
        do {
            let proof = try await token(m, register: false)
            let body: V = ["desktopToken": proof, "conversationId": V(thread), "delegationId": card.id]
            guard valid(m, session), chat.thread == thread, !chat.running else { return }
            if start {
                guard m.route == .advisor, model == m.skydive.settings.model,
                      observeOnly == m.skydive.cardObserveOnly else { return }
                try m.skydive.reserve(m, id: card.id.s, instruction: card.summary.s)
            }
            let item = try await m.api.send("advisor/desktop/" + (start ? "start" : "decline"), "POST", body)
            guard valid(m, session), item.delegationId == card.id, item.conversationId == V(thread),
                  item.summary == card.summary, item.stepId == card.stepId,
                  (start ? ["awaiting_result", "result_received"].contains(item.status.s) : item.status == "declined")
            else { throw Problem("任务说明已变化，请重新核对。") }
            record(m, item)
            guard chat.thread == thread else { return }
            if let previous = chat.turns.last, previous.blocks.list.contains(card) {
                let accepted = m.rules("beginAnswer", previous, card.id, V(start))
                let step: V = ["type": "step", "id": card.stepId, "status": start ? "done" : "declined",
                               "result": start ? "已登记本机委派。" : "已取消本次委派。"]
                chat.turns[chat.turns.count - 1] = m.rules("finishTurn", m.rules("applyEvent", accepted, step))
            }
            if edit { chat.composer = card.summary.s; m.focusAdvisor += 1 }
            chat.updating += 1
            chat.save(m)
            if start && item.status == "awaiting_result" {
                snapshot(m)
                guard item.started.flag, m.route == .advisor, m.skydive.readyForDelegation,
                      model == m.skydive.settings.model, observeOnly == m.skydive.cardObserveOnly else {
                    m.toast("委派已登记，未重复启动。请在原 Mac 核对。")
                    return
                }
                m.skydive.openDelegated(m, id: card.id.s, thread: thread, instruction: item.summary.s)
            }
        } catch {
            guard valid(m, session) else { return }
            m.report(error)
            if valid(m, session) { try? await refresh(m) }
        }
    }

    @discardableResult
    func enqueueReport(_ m: Workspace, id: String, thread: String, outcome: String, summary: String) throws -> V {
        guard valid(m, m.sessionID), receipt(id)?.conversationId == V(thread),
              receipt(id)?.status == "awaiting_result",
              !summary.trim.isEmpty, summary.count <= 1000, ["completed", "failed", "cancelled", "unverified"].contains(outcome)
        else { throw Problem("未能确认原会话，结果保留在本机。") }
        let body: V = ["conversationId": V(thread), "delegationId": V(id), "outcome": V(outcome), "result": V(summary.trim)]
        if let previous = outbox.first(where: { $0.delegationId.s == id }) {
            guard previous == body else { throw Problem("待回传结果已存在。") }
        } else {
            outbox.append(body)
            store(m)
        }
        return body
    }

    func report(_ m: Workspace, id: String, thread: String, outcome: String, summary: String) async throws {
        let session = m.sessionID
        guard valid(m, session), !sending.contains(id) else { throw Problem("另一次回传仍待核实。") }
        if let item = receipt(id), item.conversationId == V(thread), item.status == "result_received",
           item.outcome == V(outcome), item.result == V(summary.trim) { return }
        var body = try enqueueReport(m, id: id, thread: thread, outcome: outcome, summary: summary)
        sending.insert(id)
        defer { if m.sessionID == session { sending.remove(id) } }
        body.desktopToken = try await token(m, register: false)
        guard valid(m, session) else { throw CancellationError() }
        let item = try await m.api.send("advisor/desktop/result", "POST", body)
        guard valid(m, session), item.delegationId == V(id), item.conversationId == V(thread),
              item.status == "result_received", item.outcome == V(outcome), item.result == body.result
        else { throw Problem("结果尚未确认送达，请仅重试回传。") }
        outbox.removeAll { $0.delegationId == V(id) }
        record(m, item)
        if m.advisor.thread == thread { m.advisor.updating += 1 }
    }

    /// Only text inference can travel over this path. The advisor never receives window images.
    @discardableResult
    func reply(_ m: Workspace, event: V, request: V) async throws -> V {
        let session = m.sessionID
        guard valid(m, session), subscription, request.desktopModel == "codex",
              request.desktopToken.present, event.type == "desktop_model",
              event.conversationId == request.conversationId, event.conversationId == V(m.advisor.thread),
              UUID(uuidString: event.requestId.s) != nil, event.messageId == request.messageId,
              !event.prompt.s.trim.isEmpty, event.prompt.s.utf8.count <= 96 * 1024 else {
            throw Problem("本次订阅请求与原会话不匹配。")
        }
        let process = try SkydiveProcess()
        defer { process.stop() }
        var response: V = ["desktopToken": request.desktopToken, "conversationId": event.conversationId,
                           "requestId": event.requestId]
        do {
            let text = try await withTaskCancellationHandler {
                try await SkydiveCodex.predict(process, jpeg: nil, prompt: event.prompt.s)
            } onCancel: { Task { @MainActor in process.stop() } }
            guard let object = try? V.data(Data(text.utf8)), case .object = object else {
                throw Problem("顾问模型未返回可用的结构化结果。")
            }
            response.reply = V(text)
        } catch {
            guard valid(m, session), m.advisor.thread == event.conversationId.s else { throw CancellationError() }
            response.failed = true
            _ = try? await m.api.send("advisor/desktop/model", "POST", response)
            throw error
        }
        guard valid(m, session), subscription, m.advisor.thread == event.conversationId.s else { throw CancellationError() }
        let receipt = try await m.api.send("advisor/desktop/model", "POST", response)
        guard valid(m, session), receipt.accepted.flag else { throw Problem("订阅结果未能送达原会话。") }
        return receipt
    }

    func ask(_ m: Workspace, id: String, thread: String, question: String) async throws -> String {
        let session = m.sessionID
        guard valid(m, session), m.advisor.thread == thread, m.hasModelKey || subscription,
              receipt(id)?.status == "awaiting_result", receipt(id)?.conversationId == V(thread),
              !question.trim.isEmpty, question.count <= 1000 else { throw Problem("请先核实原对话和顾问个人密钥。") }
        let key = subscription ? nil : try KeyStore.read(m.owner)
        let message = questionIDs[id].flatMap { $0.0 == question ? $0.1 : nil } ?? V(UUID().uuidString.lowercased())
        questionIDs[id] = (question, message)
        var body: V = ["desktopToken": try await token(m, register: false), "conversationId": V(thread),
                       "delegationId": V(id), "question": V(question), "messageId": message, "userDirected": true]
        if subscription {
            try await SkydiveCodex.check()
            body.desktopModel = "codex"
        }
        guard valid(m, session), m.advisor.thread == thread else { throw CancellationError() }
        var reply = try await m.api.send("advisor/desktop/ask", "POST", body, model: key)
        if reply.type == "desktop_model" {
            reply = try await self.reply(m, event: reply, request: body)
        }
        guard valid(m, session), m.advisor.thread == thread, reply.messageId == message, !reply.answer.s.trim.isEmpty
        else { throw Problem("未收到本次转问的答复。") }
        questionIDs.removeValue(forKey: id)
        return reply.answer.s
    }
}

extension AdvisorState {
    func reportDesktop(_ m: Workspace, id: String, thread: String, outcome: String, summary: String) async throws {
        try await desktop.report(m, id: id, thread: thread, outcome: outcome, summary: summary)
    }
    func askDesktop(_ m: Workspace, id: String, thread: String, question: String) async throws -> String {
        try await desktop.ask(m, id: id, thread: thread, question: question)
    }
}
