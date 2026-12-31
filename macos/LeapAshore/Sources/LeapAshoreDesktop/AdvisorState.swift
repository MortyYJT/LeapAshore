import Foundation
import Observation
import Security

enum KeyStore {
    private static func lookup(_ user: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "site.mortyyjt.leapashore.desktop.provider",
            kSecAttrAccount as String: user,
        ]
    }
    static func save(_ value: ModelKey, owner: String) throws {
        guard !owner.isEmpty else { throw Problem("请先登录。") }
        var q = lookup(owner)
        let bytes = try JSONEncoder().encode(value)
        let attributes = [kSecValueData as String: bytes] as CFDictionary
        var status = SecItemUpdate(q as CFDictionary, attributes)
        if status == errSecItemNotFound {
            q[kSecValueData as String] = bytes
            q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(q as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Problem("没有保存到本机钥匙串。") }
    }
    static func read(_ user: String) throws -> ModelKey {
        guard let key = try readIfPresent(user) else {
            throw Problem("没能读取已选的模型密钥，请在设置中重新保存或移除。")
        }
        return key
    }
    static func readIfPresent(_ user: String) throws -> ModelKey? {
        var q = lookup(user)
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        q[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data
        else {
            throw Problem("钥匙串暂时无法读取，请确认访问权限后重试。")
        }
        return try JSONDecoder().decode(ModelKey.self, from: data)
    }
    /// Device identities cannot be replaced, including when two processes register at once.
    static func addDevice(_ value: String, owner: String) throws -> ModelKey {
        guard !owner.isEmpty, value.utf8.count >= 32 else { throw Problem("本机身份无效。") }
        var q = lookup(owner)
        let entry = ModelKey(provider: "desktop-device", secret: value)
        q[kSecValueData as String] = try JSONEncoder().encode(entry)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        switch SecItemAdd(q as CFDictionary, nil) {
        case errSecSuccess: return entry
        case errSecDuplicateItem: return try read(owner)
        default: throw Problem("未能在本机钥匙串中登记设备。")
        }
    }
    @discardableResult static func remove(_ user: String) -> Bool {
        let status = SecItemDelete(lookup(user) as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}

@MainActor @Observable final class AdvisorState {
    let desktop = DesktopHandoffs()
    var thread = UUID().uuidString.lowercased()
    var turns = [V]()
    var composer = ""
    var running = false
    var updating = 0
    var task: Task<Void, Never>?
    private(set) var stopRequest: Task<Void, Never>?
    private var live = UUID()
    private var persist: Task<Void, Never>?
    func reset(keepDesktop: Bool = false) {
        if !keepDesktop { desktop.clear() }
        task?.cancel()
        persist?.cancel()
        task = nil
        stopRequest = nil
        live = UUID()
        thread = UUID().uuidString.lowercased()
        turns = []
        composer = ""
        running = false
        updating += 1
    }
    func discard(_ m: Workspace) { m.prefs.removeObject(forKey: "advisor.history") }
    func restore(_ m: Workspace) {
        desktop.restore(m)
        guard m.signedIn, let history = m.prefs.string(forKey: "advisor.history") else { return }
        let result = m.rules("restore", V(history), V(m.owner))
        guard !result.conversationId.s.isEmpty else { return }
        thread = result.conversationId.s
        turns = result.turns.list
    }
    func save(_ m: Workspace) {
        persist?.cancel()
        guard m.signedIn else { return }
        let record = m.rules("serialize", V(m.owner), V(thread), .array(turns))
        if !record.s.isEmpty { m.prefs.set(record.s, forKey: "advisor.history") }
        desktop.observeProposal(m)
        desktop.snapshot(m)
    }
    func startFresh(_ m: Workspace) {
        guard !running, desktop.deciding.isEmpty else { return }
        let carry = desktop.hasCard(thread) ? "" : composer
        desktop.snapshot(m)
        discard(m)
        reset(keepDesktop: true)
        composer = carry
        m.skydive.threadChanged(m)
    }
    func stop(_ m: Workspace) {
        guard running else { return }
        let threadID = thread
        task?.cancel()
        live = UUID()
        running = false
        if let last = turns.last { turns[turns.count - 1] = m.rules("stopTurn", last) }
        save(m)
        let session = m.sessionID
        stopRequest = Task { [weak self] in
            guard session == m.sessionID else { return }
            do { try await m.api.send("advisor/stop", "POST", ["conversationId": V(threadID)]) } catch {
                if session == m.sessionID { m.toast("已停止接收，服务端是否停止尚未确认。请核对修改。") }
            }
            if session == m.sessionID { await m.refresh() }
            if self?.thread == threadID { self?.stopRequest = nil }
        }
    }
    func send(_ m: Workspace, message: String? = nil, review: V = .null, answer: (V, Bool)? = nil) {
        guard !running, desktop.deciding.isEmpty else { return }
        guard !desktop.waiting(thread) else {
            m.toast("请在原 Mac 结束任务并回传结果，或先开新对话。")
            return
        }
        guard m.signedIn else {
            m.modal = .login
            return
        }
        let text = (message ?? composer).trim
        var fields: V = ["conversationId": V(thread)]
        if let (confirm, approved) = answer {
            guard let last = turns.last, confirm.kind != "desktop", confirm.state.s == "pending", !confirm.id.s.isEmpty,
                last.blocks.list.contains(confirm)
            else {
                m.toast("这次确认已经失效。")
                return
            }
            fields.interruptId = confirm.id
            fields.approved = V(approved)
            turns[turns.count - 1] = m.rules("beginAnswer", last, confirm.id, V(approved))
        } else {
            guard !text.isEmpty, text.count <= 2000 else { return }
            if desktop.hasCard(thread) { desktop.supersedeProposal(m) }
            turns = turns.map { m.rules("voidPending", $0) }
            var fresh = m.rules("newTurn", V(UUID().uuidString.lowercased()), V(text))
            if review.present {
                fresh.review = true
                fields.materialReview = review
            }
            turns.append(fresh)
            fields.message = V(text)
            if message == nil { composer = "" }
        }
        let i = turns.count - 1
        let subscription = desktop.subscription
        let stamp = UUID()
        let session = m.sessionID
        live = stamp
        running = true
        updating += 1
        task = Task { [weak self] in
            guard let self, self.live == stamp else { return }
            // A stop addressed by conversation id must finish before another turn on that id.
            await self.stopRequest?.value
            guard !Task.isCancelled, self.live == stamp, session == m.sessionID else { return }
            var wrote = false
            do {
                let key = m.hasModelKey && !m.testing && !subscription ? try KeyStore.read(m.owner) : nil
                if subscription {
                    try await SkydiveCodex.check()
                    fields.desktopModel = "codex"
                    fields.desktopToken = try await desktop.token(m, register: true)
                } else if key != nil && !review.present && !m.account.id.s.isEmpty {
                    do { fields.desktopToken = try await desktop.token(m, register: true) }
                    catch let problem as Problem where problem.status == 404 {
                        // Previously deployed APIs do not advertise a local desktop tool.
                        m.toast("当前顾问服务还未支持本机委派。")
                    }
                }
                guard !Task.isCancelled, self.live == stamp, session == m.sessionID else { return }
                let request = fields
                var handled = Set<String>()
                try await m.api.chat(fields, model: key) { [weak self] event in
                    guard let self, self.live == stamp, session == m.sessionID, event.type.s != "done" else {
                        return
                    }
                    if event.type == "desktop_model" {
                        guard subscription, handled.count < 16, handled.insert(event.requestId.s).inserted else {
                            throw Problem("收到不匹配的订阅调用请求，已停止。")
                        }
                        _ = try await desktop.reply(m, event: event, request: request)
                        return
                    }
                    if event.write.flag && event.status.s != "running" { wrote = true }
                    let value = m.rules("applyEvent", self.turns[i], event)
                    if value.present { self.turns[i] = value }
                    self.updating += 1
                    self.persist?.cancel()
                    self.persist = Task { [weak self] in
                        try? await Task.sleep(for: .milliseconds(360))
                        if !Task.isCancelled && m.sessionID == session { self?.save(m) }
                    }
                }
                guard live == stamp, session == m.sessionID else { return }
                turns[i] = m.rules("finishTurn", turns[i])
            } catch {
                guard live == stamp, session == m.sessionID else { return }
                turns[i] = m.rules("failTurn", turns[i], V(error.localizedDescription))
                if (error as? Problem)?.status == 401 {
                    m.report(error)
                    return
                }
            }
            running = false
            updating += 1
            save(m)
            if wrote || answer != nil { await m.refresh() }
        }
    }
}
