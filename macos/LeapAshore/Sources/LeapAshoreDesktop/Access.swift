import Foundation

enum LoginMethod: String {
    case password, login, register, reset, legacy
    var signsIn: Bool { self == .password || self == .login || self == .legacy }
    var usesCode: Bool { self != .password }
    var usesPassword: Bool { self != .login && self != .legacy }

    func request(email: String, code: String, password: String) throws -> (path: String, body: V) {
        var fields: [String: V] = ["email": V(email)]
        if usesCode { fields["code"] = V(code) }
        if usesPassword { fields["password"] = V(password) }
        let path: String
        switch self {
        case .password: path = "auth/login"
        case .register: path = "auth/register"
        case .login:
            path = "auth/verify"
            fields["purpose"] = "login"
        case .legacy: path = "auth/verify"
        case .reset: throw Problem("需要重新设置密码。")
        }
        return (path, .object(fields))
    }

    static func checkPassword(_ password: String, _ confirmation: String) throws {
        let length = password.precomposedStringWithCanonicalMapping.unicodeScalars.count
        guard (15...128).contains(length) else { throw Problem("密码需为 15–128 个字符。") }
        guard password.utf8.elementsEqual(confirmation.utf8) else { throw Problem("两次密码不一致。") }
    }
}

extension Workspace {
    var localIdentity: Bool {
        signedIn && account.profileVersion.present && account.profileVersion.n == 0
            && (!displayName.trim.isEmpty || avatar != nil)
    }

    func loadIdentity() {
        if account.profileVersion.n == 0 {
            displayName = prefs.string(forKey: "name." + owner) ?? ""
            avatar = prefs.data(forKey: "avatar." + owner)
        } else {
            displayName = account.displayName.s
            let prefix = "data:image/webp;base64,"
            let url = account.avatar.s
            avatar = url.hasPrefix(prefix) ? Data(base64Encoded: String(url.dropFirst(prefix.count))) : nil
        }
    }

    func syncIdentity() async throws {
        guard signedIn, !blocked else { return }
        let stamp = sessionID
        let me = try await api.get("auth/me")
        try verifySession(stamp)
        guard me.account.email.s.lowercased() == owner, me.account.id == account.id else {
            leaveAccount()
            modal = .login
            throw Problem("登录已过期。", 401)
        }
        if me.account.profileVersion.n >= account.profileVersion.n { enter(me.account) }
    }

    func saveIdentity(_ previous: V, name: String, image: Data?) async throws {
        try authorizeWrite()
        let stamp = sessionID
        guard previous.id.present, previous.id == account.id, previous.profileVersion.present else {
            throw Problem("个人资料暂不可用。")
        }
        saving = true
        defer { saving = false }
        var fields: [String: V] = ["accountId": previous.id, "version": previous.profileVersion]
        if name.trim != previous.displayName.s || localIdentity {
            fields["displayName"] = name.trim.isEmpty ? .null : V(name.trim)
        }
        if image != avatar || localIdentity {
            fields["avatar"] = image.map { V("data:image/png;base64," + $0.base64EncodedString()) } ?? .null
        }
        guard fields.count > 2 else { return }
        let updated = try await api.send("auth/identity", "PUT", .object(fields))
        try verifySession(stamp)
        guard updated.account.id == account.id, updated.account.email.s.lowercased() == owner,
            updated.account.profileVersion.n == previous.profileVersion.n + 1
        else { throw Problem("资料同步失败。") }
        if localIdentity {
            prefs.removeObject(forKey: "name." + owner)
            prefs.removeObject(forKey: "avatar." + owner)
        }
        enter(updated.account)
    }

    func requestCode(_ email: String, method: LoginMethod) async throws -> Int {
        var fields: [String: V] = ["email": V(email)]
        if method != .legacy { fields["purpose"] = V(method.rawValue) }
        let response = try await api.send("auth/code", "POST", .object(fields))
        guard response.sent.flag else { throw Problem("验证码发送失败。") }
        return response.resendAfter.n
    }

    func resetPassword(_ email: String, code: String, password: String) async throws {
        guard !blocked, !signedIn || email == owner else { throw Problem("登录状态已变更。") }
        saving = true
        defer { saving = false }
        let response = try await api.send(
            "auth/reset-password", "POST",
            ["email": V(email), "code": V(code), "password": V(password)])
        guard response.changed.flag else { throw Problem("密码未更新。") }
        if signedIn { leaveAccount() }
        modal = .login
    }
}
