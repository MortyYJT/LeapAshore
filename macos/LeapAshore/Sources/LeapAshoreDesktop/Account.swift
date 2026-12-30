import ImageIO
import SwiftUI
import UniformTypeIdentifiers

struct SettingsSheet: View {
    let m: Workspace
    @State var tab: String
    let groups = [
        ("profile", "个人资料", "profile"), ("appearance", "外观", "circle.lefthalf.filled"),
        ("reminders", "截止提醒", "bell"), ("model", "模型密钥", "key"), ("account", "账号", "person.crop.circle"),
    ]
    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 5) {
                Text("设置").type(19, .semibold).padding(.leading, 10).padding(.bottom, 14)
                ForEach(groups, id: \.0) { row in
                    Button {
                        withAnimation(Motion.fast) { tab = row.0 }
                    } label: {
                        HStack(spacing: 10) {
                            Icon(row.2)
                            Text(row.1)
                            Spacer()
                        }.padding(.horizontal, 10).frame(height: 35)
                    }.buttonStyle(Tap(.row, selected: row.0 == tab)).qa("setting-" + row.0)
                }
                Spacer()
            }.frame(width: 152).disabled(m.saving)
            Rectangle().fill(Color.edge).frame(width: 1)
            VStack(alignment: .leading, spacing: 15) {
                SheetHeader(m: m, title: groups.first { $0.0 == tab }?.1 ?? "个人资料")
                ScrollView {
                    VStack(alignment: .leading, spacing: 17) {
                        switch tab {
                        case "appearance": AppearanceSettings(m: m)
                        case "account": AccountSettings(m: m, inSettings: true)
                        case "model": ProviderSettings(m: m)
                        case "reminders": ReminderSettings(m: m)
                        default: DisplayPreferences(m: m)
                        }
                    }.padding(2).padding(.trailing, 8).frame(maxWidth: .infinity, alignment: .leading)
                        .id(tab).transition(Motion.arrival)
                }
            }
        }.frame(maxHeight: 500)
    }
}
private struct AppearanceSettings: View {
    let m: Workspace
    var body: some View {
        HStack(spacing: 8) {
            ForEach(
                [
                    ("system", "跟随系统", "circle.lefthalf.filled"), ("light", "浅色", "sun.max"),
                    ("dark", "深色", "moon"),
                ], id: \.0
            ) { item in
                Button {
                    m.theme = item.0
                } label: {
                    VStack(spacing: 11) {
                        Icon(item.2, 20)
                        Text(item.1)
                    }.frame(maxWidth: .infinity, minHeight: 80)
                }.buttonStyle(Tap(.secondary, selected: m.theme == item.0)).qa("theme-" + item.0)
            }
        }
        Button("恢复默认外观") { m.theme = "system" }.buttonStyle(Tap(.quiet))
    }
}
private struct DisplayPreferences: View {
    let m: Workspace
    @State private var note = ""
    @State private var previous: V = .null
    @State private var name = ""
    @State private var image: Data?
    @State private var loading = false
    @State private var conflict = false
    @State private var failed = false

    var changed: Bool { name.trim != m.displayName || image != m.avatar }
    var body: some View {
        if !m.signedIn {
            Button("登录") { m.modal = .login }.buttonStyle(Tap(.primary))
        } else {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 16) {
                    Group {
                        if let data = image, let preview = NSImage(data: data) {
                            Image(nsImage: preview).resizable().scaledToFill()
                        } else {
                            Icon("profile", 38).foregroundStyle(Color.dim)
                        }
                    }.frame(width: 64, height: 64).background(Color.hover).clipShape(Circle())
                    Button("更换头像") { Task { await select() } }.buttonStyle(Tap())
                    if image != nil {
                        Button("移除") {
                            image = nil
                            note = ""
                        }.buttonStyle(Tap(.quiet))
                    }
                }
                LabeledField("昵称") {
                    TextField("", text: $name).field(36).onChange(of: name) { _, v in
                        name = String(v.prefix(30))
                        if !conflict { note = "" }
                    }.onSubmit { Task { await save() } }.qa("nickname")
                }
                if !note.isEmpty { Text(note).bodyText(13, failed ? .alert : .sub) }
                HStack(spacing: 14) {
                    if conflict {
                        Button("重新载入") { Task { await reload() } }.buttonStyle(Tap())
                    } else {
                        Button(m.localIdentity ? "同步到账号" : "保存") { Task { await save() } }
                            .buttonStyle(Tap(.primary)).disabled(!changed && !m.localIdentity)
                            .qa("identity-save")
                        if changed { Button("取消") { reset() }.buttonStyle(Tap(.quiet)) }
                    }
                    if loading || m.saving { ProgressView().controlSize(.small) }
                }
            }.disabled(loading || m.blocked).task { await reload() }
        }
        Rule()
        Button("申请背景与资料 →") {
            m.modal = nil
            m.navigate(.profile)
        }.buttonStyle(Tap(.quiet))
    }
    func reset() {
        previous = m.account
        image = m.avatar
        name = m.displayName
        conflict = false
        failed = false
        note = ""
    }
    func reload() async {
        reset()
        if m.testing { return }
        loading = true
        defer { loading = false }
        do {
            try await m.syncIdentity()
            reset()
        } catch {
            note = error.localizedDescription
            failed = true
            conflict = true
        }
    }
    func save() async {
        guard !loading, !conflict, !m.blocked, changed || m.localIdentity else { return }
        do {
            try await m.saveIdentity(previous, name: name, image: image)
            reset()
            note = "已同步"
        } catch {
            if (error as? Problem)?.status == 401 {
                m.report(error)
                return
            }
            conflict = (error as? Problem)?.status == 409
            failed = true
            note = error.localizedDescription
        }
    }
    func select() async {
        let chooser = NSOpenPanel()
        let owner = m.owner
        chooser.allowedContentTypes = [.jpeg, .png, .webP]
        chooser.canChooseDirectories = false
        guard await chooser.begin() == .OK, let url = chooser.url, owner == m.owner else { return }
        do {
            guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 5 * 1024 * 1024
            else { throw Problem("请选择 5 MB 以内的图片。") }
            let opts =
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 256,
                ] as CFDictionary
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                let image = CGImageSourceCreateThumbnailAtIndex(src, 0, opts),
                let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
            else { throw Problem("未能读取图片。") }
            self.image = data
            failed = false
            note = ""
        } catch {
            failed = true
            note = error.localizedDescription
        }
    }
}
struct AccountSettings: View {
    let m: Workspace
    var inSettings = false
    @State private var deleting = false
    @State private var typed = ""
    @State private var note = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Head(title: m.signedIn ? "登录邮箱" : "未登录")
                    if m.signedIn { Text(m.owner).bodyText() }
                }
                Spacer()
                if m.signedIn {
                    Button("退出登录") { Task { await leave(false) } }.buttonStyle(Tap())
                } else {
                    Button("登录") { m.modal = .login }.buttonStyle(Tap(.primary))
                }
            }
            Rule()
            if m.signedIn && m.accessVersion >= 2 {
                HStack {
                    Head(title: "登录密码")
                    Spacer()
                    Button(m.account.hasPassword.flag ? "修改密码" : "设置密码") { m.modal = .login }.buttonStyle(Tap())
                        .qa(inSettings ? "set-password" : "account-set-password")
                }
                Rule()
            }
            Button("隐私政策 →") {
                m.modal = nil
                m.navigate(.privacy)
            }.buttonStyle(Tap(.quiet))
            if m.signedIn {
                Rule()
                if !deleting {
                    Button("删除账号") { deleting = true }.buttonStyle(Tap(.negative))
                } else {
                    Text("永久删除账号、申请记录、选校组合、材料、对话和提醒，无法恢复。").bodyText(13, .alert)
                    TextField("输入登录邮箱", text: $typed).field()
                    HStack {
                        Button("确认永久删除") { Task { await leave(true) } }.buttonStyle(Tap(.destructive)).disabled(
                            typed.trim.lowercased() != m.owner)
                        Button("取消") {
                            deleting = false
                            typed = ""
                        }.buttonStyle(Tap())
                    }
                }
            }
            if !note.isEmpty { Text(note).bodyText(13, .alert) }
        }.disabled(m.blocked)
    }
    func leave(_ remove: Bool) async {
        guard !remove || typed.trim.lowercased() == m.owner else { return }
        do { try await m.signOut(remove: remove) } catch { note = error.localizedDescription }
    }
}
