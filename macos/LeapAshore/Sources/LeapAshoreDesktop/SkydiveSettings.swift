import Foundation
import Observation
import SwiftUI

enum SkydiveModel: String, CaseIterable {
    case codex
    case gpt54 = "gpt-5.4"
    case gpt54Mini = "gpt-5.4-mini"

    var label: String {
        switch self {
        case .codex: return "ChatGPT 订阅 · Codex"
        case .gpt54: return "OpenAI API · GPT-5.4"
        case .gpt54Mini: return "OpenAI API · GPT-5.4 mini"
        }
    }
}

/// Vision credentials never enter the advisor's account slot or HTTP transport.
@MainActor @Observable final class SkydiveSettings {
    private(set) var model: SkydiveModel?
    private(set) var savedAPI = false
    @ObservationIgnored private var session: UUID?
    @ObservationIgnored private var guestKey: String?
    private static let address = "https://api.openai.com/v1/chat/completions"

    static func keySlot(accountID: String) -> String? {
        guard !accountID.isEmpty else { return nil }
        return "vision:openai:\(address):account:\(accountID)"
    }

    /// The signed CLI owns the user's local subscription login. No API key is
    /// discovered from the environment, and a saved API choice is never replaced.
    static func preferredModel(stored: String?, hasKey: Bool, useLocalLogin: Bool) -> SkydiveModel? {
        if let stored {
            guard let model = SkydiveModel(rawValue: stored), model == .codex || hasKey else { return nil }
            return model
        }
        return !hasKey && useLocalLogin ? .codex : nil
    }

    func load(_ m: Workspace) {
        guard session != m.sessionID else { return }
        reset()
        session = m.sessionID
        let slot = Self.keySlot(accountID: m.account.id.s)
        let stored = slot.flatMap { m.prefs.string(forKey: $0 + ".model") }
        savedAPI = slot.map { m.prefs.bool(forKey: $0 + ".configured") } ?? false
        model = Self.preferredModel(stored: stored, hasKey: savedAPI, useLocalLogin: !m.testing)
    }

    func save(_ m: Workspace, selection: SkydiveModel, key: String) throws {
        guard session == m.sessionID else { throw Problem("账号已切换，请重新打开设置。") }
        let slot = Self.keySlot(accountID: m.account.id.s)
        if selection != .codex {
            let secret = key.trim
            if !secret.isEmpty {
                try Self.checkFormat(secret)
                if let slot {
                    try KeyStore.save(ModelKey(provider: "openai", secret: secret), owner: slot)
                    m.prefs.set(true, forKey: slot + ".configured")
                } else {
                    guestKey = secret
                }
                savedAPI = true
            } else {
                _ = try apiKey(m)
            }
        }
        if let slot { m.prefs.set(selection.rawValue, forKey: slot + ".model") }
        model = selection
    }

    static func checkFormat(_ secret: String) throws {
        guard !secret.isEmpty, secret.utf8.count <= 4096,
            secret.utf8.allSatisfy({ (33...126).contains($0) })
        else { throw Problem("请检查个人 API 密钥，不能含有空格或换行。") }
    }

    func apiKey(_ m: Workspace) throws -> String {
        guard session == m.sessionID, savedAPI else { throw Problem("请先配置个人视觉 API 密钥。") }
        let secret: String
        if let slot = Self.keySlot(accountID: m.account.id.s) {
            let key = try KeyStore.read(slot)
            guard key.provider == "openai" else { throw Problem("密钥接收方已变化，请重新配置。") }
            secret = key.secret
        } else {
            secret = guestKey ?? ""
        }
        try Self.checkFormat(secret)
        return secret
    }

    func remove(_ m: Workspace) throws {
        guard session == m.sessionID else { throw Problem("账号已切换。") }
        if let slot = Self.keySlot(accountID: m.account.id.s) {
            if model != .codex { m.prefs.set("removed", forKey: slot + ".model") }
            guard KeyStore.remove(slot) else {
                if model != .codex { model = nil }
                throw Problem("未能删除钥匙串中的视觉密钥。请解锁钥匙串并重试。")
            }
            m.prefs.removeObject(forKey: slot + ".configured")
        }
        guestKey = nil
        savedAPI = false
        if model != .codex { model = nil }
    }

    static func deleteAccount(_ m: Workspace) -> Bool {
        guard let slot = keySlot(accountID: m.account.id.s) else { return true }
        m.prefs.removeObject(forKey: slot + ".configured")
        m.prefs.removeObject(forKey: slot + ".model")
        return m.testing || KeyStore.remove(slot)
    }

    func reset() {
        session = nil
        model = nil
        guestKey = nil
        savedAPI = false
    }
}

struct SkydiveSettingsView: View {
    let m: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var selection = SkydiveModel.codex
    @State private var secret = ""
    @State private var error = ""
    @State private var verified = false
    @State private var checking: Task<Void, Never>?
    private var settings: SkydiveSettings { m.skydive.settings }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("MiniSkydive 视觉服务").type(17, .semibold)
            Picker("使用方式", selection: $selection) {
                ForEach(SkydiveModel.allCases, id: \.self) { option in
                    Text(option.label).tag(option)
                }
            }.disabled(checking != nil)
            if selection == .codex {
                Text("本机已登录的 Codex CLI 会将整个可见桌面的画面和必要任务文字发往 OpenAI，使用你的 ChatGPT 订阅额度。")
                    .bodyText(13)
                HStack(spacing: 9) {
                    Button("检查 Codex 登录") { check(use: false) }
                        .buttonStyle(Tap(.secondary, small: true)).disabled(checking != nil)
                    if checking != nil { ProgressView().controlSize(.small) }
                    if verified { Text("本机已登录").type(12, .regular, .sub) }
                }
            } else {
                Text("整个可见桌面的画面和必要任务文字会由本机直发 api.openai.com，费用由个人 API 账号承担。")
                    .bodyText(13)
                SecureField(settings.savedAPI ? "留空使用已保存的 API 密钥" : "OpenAI API 密钥", text: $secret)
                    .field(35).accessibilityLabel("OpenAI 视觉 API 密钥")
                Text(m.account.id.s.isEmpty ? "未登录鱼跃彼岸，密钥只保留到登录或退出应用。" : "密钥保存在这台 Mac 的钥匙串，仅供当前账号的桌面视觉任务使用。")
                    .bodyText(12)
            }
            if !error.isEmpty { Text(error).bodyText(13, .alert).textSelection(.enabled) }
            Rule()
            HStack(spacing: 10) {
                if settings.savedAPI {
                    Button("移除视觉密钥") {
                        do {
                            m.skydive.pauseForSettings()
                            try settings.remove(m)
                            secret = ""
                            error = ""
                        } catch { self.error = error.localizedDescription }
                    }.buttonStyle(Tap(.negative)).disabled(checking != nil)
                }
                Spacer(minLength: 4)
                Button("取消") { dismiss() }.buttonStyle(Tap(.secondary)).keyboardShortcut(.cancelAction)
                Button("保存") {
                    if selection == .codex { check(use: true) } else { save() }
                }.buttonStyle(Tap(.primary)).disabled(
                    checking != nil || (selection != .codex && !settings.savedAPI && secret.trim.isEmpty))
            }
        }.padding(22).frame(width: 414).background(Color.float)
            .onAppear {
                settings.load(m)
                selection = settings.model ?? .codex
            }
            .onChange(of: selection) { _, _ in
                secret = ""
                error = ""
                verified = false
            }
            .onChange(of: m.sessionID) { _, _ in dismiss() }
            .onDisappear {
                checking?.cancel()
                checking = nil
                secret = ""
            }
    }

    private func check(use: Bool) {
        guard checking == nil else { return }
        error = ""
        verified = false
        let session = m.sessionID
        checking = Task { @MainActor in
            defer { checking = nil }
            do {
                try await SkydiveCodex.check()
                guard !Task.isCancelled, session == m.sessionID else { return }
                verified = true
                if use { save() }
            } catch {
                guard !Task.isCancelled, session == m.sessionID else { return }
                self.error = error.localizedDescription
            }
        }
    }

    private func save() {
        do {
            m.skydive.pauseForSettings()
            try settings.save(m, selection: selection, key: secret)
            secret = ""
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
