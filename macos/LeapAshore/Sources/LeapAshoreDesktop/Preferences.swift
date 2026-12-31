import SwiftUI

struct ReminderSettings: View {
    let m: Workspace
    @State private var current: V = .null
    @State private var entry = ""
    @State private var warning = ""
    @State private var loading = false
    @State private var conflict: V = .null
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !m.signedIn {
                Button("登录") { m.modal = .login }.buttonStyle(Tap(.primary))
            } else if current.version.present {
                Toggle(
                    "申请截止日期邮件提醒",
                    isOn: Binding(
                        get: { current.enabled.flag }, set: { v in Task { await change(["enabled": V(v)]) } })
                )
                .toggleStyle(.switch).disabled(loading || m.blocked)
                Text(m.owner).bodyText(13)
                if current.unsubscribedAt.present {
                    Text("上次退订于 " + current.unsubscribedAt.s.prefix(10)).bodyText(13)
                }
                Rule()
                Head(title: "提前几天提醒")
                Rows(gap: 6) {
                    ForEach(current.leadDays.list, id: \.n) { days in
                        Button {
                            let copy = m.rules("removeLead", current.leadDays, days)
                            Task { await change(["leadDays": copy]) }
                        } label: {
                            Text("提前 \(days.n) 天")
                            if current.leadDays.list.count > 1 { Icon("close", 12) }
                        }.buttonStyle(Tap(.secondary, small: true)).disabled(
                            loading || current.leadDays.list.count <= 1 || m.blocked)
                    }
                }
                HStack {
                    TextField("1–90", text: $entry).field().frame(width: 94).onSubmit { add() }
                    Text("天").type(13, .regular, .sub)
                    Button("添加") { add() }.buttonStyle(Tap()).disabled(loading || m.blocked)
                }
                if conflict.present {
                    Button("按本次修改重新保存") { Task { await change(conflict) } }.buttonStyle(Tap()).disabled(
                        loading || m.blocked)
                }
            } else if loading {
                ProgressView().controlSize(.small)
            } else {
                Button("重新读取") { Task { await load() } }.buttonStyle(Tap())
            }
            if !warning.isEmpty { Text(warning).bodyText(13, .caution) }
            Button("用邮件中的链接退订") {
                m.modal = nil
                m.navigate(.unsubscribe(""))
            }.buttonStyle(Tap(.quiet))
        }.task { if m.signedIn { await load() } }
    }
    func add() {
        let problem = m.rules("leadProblem", V(entry), current.leadDays)
        if problem.present {
            warning = problem.s
            return
        }
        guard let n = Int(entry.trim) else { return }
        let days = m.rules("addLead", current.leadDays, V(n))
        Task { await change(["leadDays": days]) }
    }
    func load() async {
        let session = m.sessionID
        loading = true
        warning = ""
        defer { loading = false }
        do {
            let reply = try await m.api.get("reminders/settings")
            try m.verifySession(session)
            current = reply
        } catch { warning = error.localizedDescription }
    }
    func change(_ fields: V) async {
        guard !loading, !m.blocked, current.version.present else { return }
        let session = m.sessionID
        warning = ""
        loading = true
        m.saving = true
        defer {
            loading = false
            m.saving = false
        }
        do {
            let response = try await m.api.send(
                "reminders/settings", "PUT", fields.with(["baseVersion": current.version]))
            try m.verifySession(session)
            current = response
            entry = ""
            conflict = .null
            m.toast("提醒设置已保存")
        } catch let error as Problem where error.status == 409 {
            await load()
            conflict = fields
            if warning.isEmpty { warning = "其他设备已更改设置。这里显示最新版本，请核对后决定是否重新保存。" }
        } catch { warning = error.localizedDescription }
    }
}
struct UnsubscribeScreen: View {
    let m: Workspace
    @State var link: String
    @State private var note = ""
    @State private var busy = false
    @State private var done = false
    var token: String? {
        guard let url = URLComponents(string: link.trim), url.scheme == "https",
            url.host == URL(string: API.site)?.host,
            url.path == "/reminders/unsubscribe",
            let value = url.queryItems?.first(where: { $0.name == "token" })?.value
        else { return nil }
        return value.nonempty
    }
    var body: some View {
        Page {
            Splash(title: done ? "已退订截止提醒" : "退订截止提醒")
            if !done {
                SecureField("退订链接", text: $link).field()
                if !note.isEmpty { Text(note).bodyText(13, .alert) }
                Button("确认退订") {
                    Task {
                        guard let token else {
                            note = "请输入完整的退订链接。"
                            return
                        }
                        busy = true
                        defer { busy = false }
                        do {
                            try await m.api.send("reminders/unsubscribe", "POST", ["token": V(token)])
                            link = ""
                            done = true
                        } catch { note = error.localizedDescription }
                    }
                }.buttonStyle(Tap(.primary)).disabled(busy || link.isEmpty)
            }
            Button("返回总览") { m.navigate(.overview) }.buttonStyle(Tap())
        }
    }
}
struct ProviderSettings: View {
    let m: Workspace
    @State private var provider = "deepseek"
    @State private var key = ""
    @State private var note = ""
    @State private var good = false
    @State private var busy = false
    var configured: String { m.prefs.string(forKey: "provider." + m.owner) ?? "" }
    var model: V { m.config.models.list.first { $0.id.s == provider } ?? .null }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !m.signedIn {
                Button("登录") { m.modal = .login }.buttonStyle(Tap(.primary))
            } else {
                if m.hasModelKey {
                    HStack {
                        Pill("已保存")
                        Text(m.config.models.list.first { $0.id.s == configured }?.label.or("已配置模型") ?? "已配置模型")
                        Spacer()
                        Button("测试已保存的密钥") { Task { await test(saved: true) } }.buttonStyle(Tap(.quiet))
                        Button("移除") { remove() }.buttonStyle(Tap(.negative))
                    }
                    Rule()
                }
                Picker("提供商", selection: $provider) {
                    ForEach(m.config.models.list, id: \.id) { p in Text(p.label.s).tag(p.id.s) }
                }.pickerStyle(.segmented).labelsHidden()
                Text(model.model.s).type(13, .medium, .sub)
                SecureField(m.hasModelKey ? "输入新的 API Key" : "API Key", text: $key).field(36)
                if !key.trim.isEmpty { Text("密钥经鱼跃彼岸转发，费用由个人账户承担。").bodyText(12, .caution) }
                HStack {
                    Button("保存") { save() }.buttonStyle(Tap(.primary)).disabled(key.trim.isEmpty)
                    Button("测试") { Task { await test(saved: false) } }.buttonStyle(Tap()).disabled(
                        key.trim.isEmpty)
                    if busy { ProgressView().controlSize(.small) }
                }
                if !note.isEmpty { Text(note).bodyText(13, good ? .track("green") : .alert) }
            }
        }.disabled(busy || m.advisor.running).onAppear { if !configured.isEmpty { provider = configured } }
    }
    func draft() throws -> ModelKey {
        let issue = m.rules("keyProblem", V(key))
        if issue.present { throw Problem(issue.s) }
        return .init(provider: provider, secret: key.trim)
    }
    func save() {
        do {
            let new = try draft()
            guard !m.testing else { return }
            try KeyStore.save(new, owner: m.owner)
            m.prefs.set(provider, forKey: "provider." + m.owner)
            m.prefs.set(true, forKey: "key." + m.owner)
            key = ""
            note = "已保存到本机钥匙串。"
            good = true
            m.hasModelKey = true
            m.advisor.desktop.useSubscription(false, in: m)
        } catch {
            note = error.localizedDescription
            good = false
        }
    }
    func test(saved: Bool) async {
        guard !m.testing else { return }
        busy = true
        note = ""
        defer { busy = false }
        do {
            let selected = try saved ? KeyStore.read(m.owner) : draft()
            let result = try await m.api.send("advisor/key/check", model: selected)
            let label =
                m.config.models.list.first { $0.id.s == selected.provider }?.label ?? V(selected.provider)
            let answer = m.rules("keyCheckResult", 200, result, label)
            note = answer.message.s
            good = answer.ok.flag
        } catch {
            note = error.localizedDescription
            good = false
        }
    }
    func remove() {
        guard !m.testing, KeyStore.remove(m.owner) else {
            note = "未能移除密钥。"
            good = false
            return
        }
        m.prefs.removeObject(forKey: "provider." + m.owner)
        m.prefs.removeObject(forKey: "key." + m.owner)
        m.hasModelKey = false
        key = ""
        good = true
        note = "已移除，后续对话使用平台默认模型。"
    }
}
