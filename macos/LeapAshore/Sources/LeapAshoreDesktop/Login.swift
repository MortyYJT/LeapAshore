import SwiftUI

struct LoginScreen: View {
    let m: Workspace
    @State private var method: LoginMethod = .password
    @State private var email = ""
    @State private var code = ""
    @State private var password = ""
    @State private var confirmation = ""
    @State private var reveal = false
    @State private var alert = ""
    @State private var notice = ""
    @State private var next = Date.distantPast
    @State private var sent = ""
    @State private var requesting = false
    @FocusState private var focus: Input?
    @Environment(\.accessibilityReduceMotion) private var reduce

    enum Input { case email, code, password, confirmation }
    var address: String { m.rules("normalizeEmail", V(email)).s }
    var busy: Bool { m.blocked || requesting }
    var title: String {
        if method == .register { return "注册" }
        if method == .reset { return m.signedIn && !m.account.hasPassword.flag ? "设置密码" : "重置密码" }
        return "登录"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SheetHeader(m: m, title: title)
            if let program = m.pendingProgram {
                Text("待加入 · " + program.name.s).type(13, .medium, .sub).lineLimit(1).truncationMode(.middle)
            }
            if method.signsIn && m.accessVersion >= 2 {
                HStack(spacing: 3) {
                    modeButton("密码登录", .password)
                    modeButton("验证码登录", .login)
                }.padding(3).background(Color.rail, in: RoundedRectangle(cornerRadius: 8))
            }
            LabeledField("邮箱") {
                TextField("", text: $email).field(38).textContentType(.emailAddress).focused(
                    $focus, equals: .email
                )
                .disabled(m.signedIn || busy).qa("email")
                .onChange(of: email) { _, _ in
                    code = ""
                    notice = ""
                    alert = ""
                }
                .onSubmit { if method.usesCode { Task { await request() } } else { focus = .password } }
            }
            if method.usesCode { codeField }
            if method.usesPassword { passwordField }
            if !method.signsIn {
                LabeledField("确认密码") {
                    SecureField("", text: $confirmation).textContentType(.newPassword).field(38)
                        .focused($focus, equals: .confirmation).disabled(busy).qa("confirm-password")
                        .onSubmit { Task { await submit() } }
                }
            }
            if !alert.isEmpty {
                Text(alert).bodyText(13, .alert)
            } else if !notice.isEmpty {
                Text(notice).bodyText(13, .sub)
            }
            if method == .reset { Text("密码更新后所有设备将退出登录。").bodyText(12, .caution) }
            Button {
                Task { await submit() }
            } label: {
                Text(m.saving ? "提交中…" : title).frame(maxWidth: .infinity).frame(height: 24)
            }.buttonStyle(Tap(.primary)).disabled(busy).qa("auth-submit")
            if !m.signedIn {
                HStack(spacing: 12) {
                    if method.signsIn && m.accessVersion >= 2 {
                        Button("注册账号") { change(.register) }.qa("register")
                        Spacer()
                        Button("忘记密码") { change(.reset) }.qa("forgot")
                    } else if !method.signsIn {
                        Button("返回登录") { change(.password) }.qa("return-login")
                    }
                    if !method.signsIn || m.accessVersion < 2 { Spacer() }
                }.buttonStyle(Tap(.quiet)).disabled(busy)
                if method != .reset {
                    Button("隐私政策") {
                        m.modal = nil
                        m.navigate(.privacy)
                    }.buttonStyle(Tap(.quiet))
                        .frame(maxWidth: .infinity).disabled(busy)
                }
            }
        }
        .onAppear {
            if m.signedIn {
                email = m.owner
                method = .reset
            } else if m.accessVersion < 2 {
                method = .legacy
            }
            focus = m.signedIn ? .code : .email
        }
        .onChange(of: m.accessVersion) { _, version in
            if !m.signedIn && version < 2 { change(.legacy) }
        }
        .animation(reduce ? nil : Motion.fast, value: method)
    }

    func modeButton(_ label: String, _ target: LoginMethod) -> some View {
        Button {
            if method != target { change(target) }
        } label: {
            Text(label).type(13, method == target ? .semibold : .regular, method == target ? .ink : .sub)
                .frame(maxWidth: .infinity).frame(height: 32).contentShape(Rectangle())
                .background(method == target ? Color.float : Color.clear, in: RoundedRectangle(cornerRadius: 6))
        }.buttonStyle(.plain).disabled(busy).qa("mode-" + target.rawValue)
    }

    var codeField: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("邮箱验证码").type(13, .medium, .sub)
            HStack(spacing: 10) {
                TextField("6 位数字", text: $code).field(38).focused($focus, equals: .code)
                    .textContentType(.oneTimeCode).accessibilityLabel("邮箱验证码")
                    .onSubmit { if method.signsIn { Task { await submit() } } else { focus = .password } }
                    .onChange(of: code) { _, v in
                        code = String(v.filter { $0.isASCII && $0.isNumber }.prefix(6))
                    }
                    .disabled(busy).qa("code")
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    let wait = remaining(ctx.date)
                    Button(requesting ? "发送中…" : wait > 0 ? "\(wait) 秒后重发" : "发送验证码") {
                        Task { await request() }
                    }.buttonStyle(Tap()).disabled(wait > 0 || busy).qa("request-code")
                }
            }
        }
    }

    var passwordField: some View {
        let label = method == .password ? "密码" : method == .register ? "设置密码" : "新密码"
        let placeholder = method == .password ? "" : "15–128 个字符"
        return VStack(alignment: .leading, spacing: 6) {
            Text(label).type(13, .medium, .sub)
            Group {
                if reveal {
                    TextField(placeholder, text: $password)
                } else {
                    SecureField(placeholder, text: $password)
                }
            }
            .textContentType(method == .password ? .password : .newPassword)
            .focused($focus, equals: .password).padding(.trailing, 37).field(38)
            .overlay(alignment: .trailing) {
                Button {
                    reveal.toggle()
                    focus = .password
                } label: {
                    Image(systemName: reveal ? "eye.slash" : "eye").foregroundStyle(Color.sub).frame(
                        width: 36, height: 36)
                }.buttonStyle(.plain).accessibilityLabel(reveal ? "隐藏密码" : "显示密码").qa("reveal-password")
            }.onSubmit { if method.signsIn { Task { await submit() } } else { focus = .confirmation } }
            .accessibilityLabel(label).disabled(busy).qa("password")
        }
    }

    func change(_ next: LoginMethod) {
        alert = ""
        notice = ""
        code = ""
        password = ""
        confirmation = ""
        reveal = false
        method = next
        focus = email.isEmpty ? .email : next.usesCode ? .code : .password
    }
    func remaining(_ now: Date) -> Int { address == sent ? max(0, Int(ceil(next.timeIntervalSince(now)))) : 0 }
    func delay(_ seconds: Int) {
        sent = address
        next = Date().addingTimeInterval(Double(seconds))
    }
    func request() async {
        guard !busy, remaining(Date()) == 0 else { return }
        guard m.rules("isPlausibleEmail", V(address)).flag else {
            alert = "请输入有效的邮箱。"
            return
        }
        alert = ""
        notice = ""
        requesting = true
        defer { requesting = false }
        do {
            let limit = try await m.requestCode(address, method: method)
            delay(limit)
            code = ""
            focus = .code
            notice = "验证码已发送"
        } catch {
            alert = error.localizedDescription
            if let retry = (error as? Problem)?.reply.detail.retryAfter.n { delay(retry) }
        }
    }
    func submit() async {
        guard !busy else { return }
        alert = ""
        notice = ""
        do {
            guard m.rules("isPlausibleEmail", V(address)).flag else { throw Problem("请输入有效的邮箱。") }
            if method.usesCode && !m.rules("isSixDigits", V(code)).flag { throw Problem("请输入 6 位验证码。") }
            if method == .password && password.isEmpty { throw Problem("请输入密码。") }
            if !method.signsIn { try LoginMethod.checkPassword(password, confirmation) }
            if method == .reset {
                try await m.resetPassword(address, code: code, password: password)
                change(.password)
                notice = "密码已更新，请重新登录。"
            } else {
                try await m.login(address, code, method: method, password: password)
            }
        } catch {
            alert = error.localizedDescription
            if let reason = (error as? Problem)?.reply.detail.code.s,
                ["code_expired", "too_many_attempts"].contains(reason)
            {
                code = ""
            }
        }
    }
}
