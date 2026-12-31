import AppKit
import SwiftUI

struct SkydiveMark: View {
    var body: some View {
        Canvas { context, _ in
            let petal = Color(0x989898, 0x838383)
            let pointer = Color(0x212121, 0x212121)
            var flower = Path(ellipseIn: CGRect(x: 3, y: 3, width: 18, height: 18))
            for i in 0..<12 {
                let angle = Double(i) * .pi / 6
                flower.addEllipse(in: CGRect(x: 9 + 9 * cos(angle), y: 9 + 9 * sin(angle), width: 6, height: 6))
            }
            context.fill(flower, with: .color(petal))
            var cursor = Path()
            cursor.move(to: CGPoint(x: 7.4, y: 7.2))
            cursor.addLine(to: CGPoint(x: 16.9, y: 10.6))
            cursor.addLine(to: CGPoint(x: 13.1, y: 12))
            cursor.addLine(to: CGPoint(x: 16.4, y: 15.4))
            cursor.addLine(to: CGPoint(x: 15.3, y: 16.5))
            cursor.addLine(to: CGPoint(x: 12, y: 13.1))
            cursor.addLine(to: CGPoint(x: 10.5, y: 16.9))
            cursor.closeSubpath()
            context.fill(cursor, with: .color(pointer))
            context.stroke(cursor, with: .color(pointer), style: StrokeStyle(lineWidth: 1.25, lineJoin: .round))
        }.frame(width: 24, height: 24).accessibilityHidden(true)
    }
}

struct Avatar: View {
    let m: Workspace
    var size: CGFloat = 24
    var body: some View {
        Group {
            if let data = m.avatar, let img = NSImage(data: data) {
                Image(nsImage: img).resizable().scaledToFill()
            } else {
                Icon("profile", size * 0.65).foregroundStyle(Color.dim)
            }
        }.frame(width: size, height: size).background(Color.hover).clipShape(Circle())
    }
}
struct Rail: View {
    let m: Workspace
    let folded: Bool
    @State private var accountMenu = false
    @Namespace private var navigation
    @Environment(\.accessibilityReduceMotion) private var reduce
    private var sync: String {
        if m.offline { return "离线 · 重试" }
        if !m.partial.isEmpty { return "同步失败 · 重试" }
        if let t = m.lastSync { return "已同步 " + t.formatted(date: .omitted, time: .shortened) }
        return "正在同步…"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            top.padding(.bottom, 12)
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Route.rail, id: \.self) { page in
                        if page == .applications {
                            if folded { Rule().padding(.vertical, 8) }
                            else {
                                Text("申请工作区").type(12, .regular, .dim)
                                    .padding(.leading, 12).padding(.top, 19).padding(.bottom, 5)
                            }
                        }
                        nav(page)
                        if page == .advisor && folded && m.route != .advisor {
                            dockButton.frame(maxWidth: .infinity)
                        }
                    }
                    if !m.stats.rows.list.isEmpty
                        && (m.signedIn || [Route.overview, .roadmap, .materials].contains(m.route))
                    {
                        if !folded {
                            HStack(spacing: 8) {
                                Text(m.signedIn ? "申请项目" : "示例项目").type(12, .regular, .dim)
                                if !m.signedIn { Pill() }
                            }.padding(.leading, 12).padding(.top, 27).padding(.bottom, 6)
                        } else {
                            Rule().padding(.vertical, 14)
                        }
                        ForEach(m.stats.rows.list, id: \.record.id.s) { row in
                            Button {
                                m.mark(row.record.id.s)
                                if !m.picked.isEmpty && ![Route.overview, .materials, .advisor, .roadmap].contains(m.route) {
                                    m.navigate(.overview)
                                }
                            } label: {
                                HStack(spacing: 10) {
                                    Bullet(row: row, small: folded)
                                    if !folded {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(row.record.school.s)
                                                .foregroundStyle(!m.picked.isEmpty && m.picked != row.record.id.s
                                                    ? Color.sub : Color.ink)
                                                .lineLimit(1).truncationMode(.tail)
                                            if row.shared.flag {
                                                Text(row.program.s).type(12, .regular, .dim).lineLimit(1)
                                            }
                                        }.frame(maxWidth: .infinity, alignment: .leading)
                                        Countdown(row: row, sidebar: true)
                                    }
                                }.padding(.horizontal, folded ? 2 : 10).frame(
                                    maxWidth: .infinity, alignment: .leading
                                )
                                .frame(minHeight: row.shared.flag && !folded ? 44 : 34)
                            }.buttonStyle(Tap(.row, selected: m.picked == row.record.id.s))
                                .help(row.record.school.s + " · " + row.program.s).qa("pick-" + row.code.s)
                        }
                    }
                }.padding(.vertical, 2)
            }
            Rule().padding(.top, 12).padding(.bottom, 10)
            if m.signedIn || m.offline {
                Button {
                    Task { await m.refresh() }
                } label: {
                    HStack(spacing: 8) {
                        if m.isRefreshing {
                            ProgressView().controlSize(.mini).frame(width: 16)
                        } else {
                            Icon(m.signedIn && m.partial.isEmpty && !m.offline ? "synced" : "unsynced")
                        }
                        if !folded { Text(sync).lineLimit(1) }
                    }.type(12, .regular, m.offline || !m.partial.isEmpty ? .alert : .dim)
                        .padding(.horizontal, 12).frame(maxWidth: .infinity, alignment: .leading).frame(
                            height: 28)
                }.buttonStyle(Tap(.row)).help(sync).qa("sync")
            }
            if folded {
                if !m.signedIn { signInButton }
                accountButton
                skydiveButton
            } else {
                HStack(spacing: 4) {
                    if !m.signedIn { signInButton }
                    accountButton
                    skydiveButton
                }
            }
        }.padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 4).background(Color.rail)
            .overlay(alignment: .trailing) { Rectangle().fill(Color.edge).frame(width: 1) }
            .animation(reduce ? nil : Motion.slide, value: m.picked)
            .onChange(of: m.advisor.thread) { _, _ in m.skydive.threadChanged(m) }
    }
    private var skydiveButton: some View {
        Button {
            m.skydive.open(m)
        } label: {
            SkydiveMark().frame(width: folded ? 40 : 28, height: 36)
        }.buttonStyle(Tap(.row)).help("启动 MiniSkydive").accessibilityLabel("启动 MiniSkydive")
            .qa("launch-miniskydive")
    }
    private var signInButton: some View {
        Button {
            m.modal = .login
        } label: {
            HStack(spacing: 9) {
                Icon("profile", 18).frame(width: 22)
                if !folded { Text("登录").type(14, .medium) }
            }.padding(.horizontal, 8).frame(maxWidth: .infinity, alignment: .leading).frame(height: 36)
        }.buttonStyle(Tap(.row)).help("登录").qa("rail-login")
    }
    private var accountButton: some View {
        Button {
            accountMenu.toggle()
        } label: {
            HStack(spacing: 8) {
                if m.signedIn {
                    Avatar(m: m)
                    if !folded { Text(m.identity).type(13).lineLimit(1) }
                } else {
                    Icon("gearshape", 17).foregroundStyle(Color.sub).frame(width: 22)
                }
            }.padding(.horizontal, 8).frame(maxWidth: .infinity, alignment: .leading).frame(height: 36)
        }.frame(maxWidth: m.signedIn ? .infinity : 38)
            .buttonStyle(Tap(.row, selected: accountMenu)).help(m.signedIn ? "我的" : "设置")
            .qa("account")
            .popover(isPresented: $accountMenu, arrowEdge: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    if m.signedIn {
                        Text(m.owner).type(12, .regular, .dim).padding(8)
                        Rule()
                    }
                    menuEntry("profile", "申请背景与资料") { m.navigate(.profile) }
                    menuEntry("materials", "材料") { m.navigate(.materials) }
                    if m.admin { menuEntry("checkmark.seal", "人工核验") { m.navigate(.admin) } }
                    if m.localIdentity { menuEntry("synced", "同步本机资料") { m.modal = .settings("profile") } }
                    menuEntry("gearshape", "设置") { m.modal = .settings("profile") }
                    menuEntry("hand.raised", "隐私政策") { m.navigate(.privacy) }
                    Rule().padding(.vertical, 3)
                    if m.signedIn {
                        menuEntry("rectangle.portrait.and.arrow.right", "退出登录") {
                            m.modal = .settings("account")
                        }
                    } else {
                        menuEntry("profile", "登录") { m.modal = .login }
                    }
                }.padding(7).frame(width: 226).background(Color.float)
            }
    }
    private func menuEntry(_ icon: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button {
            accountMenu = false
            action()
        } label: {
            HStack(spacing: 9) {
                Icon(icon)
                Text(title)
                Spacer()
            }.padding(8)
        }.buttonStyle(Tap(.row))
    }
    @ViewBuilder private var top: some View {
        if folded {
            VStack(spacing: 6) {
                Button {
                    m.folded = false
                    m.prefs.set(false, forKey: "folded")
                    if m.dock { m.setDock(false) }
                } label: {
                    Mark().frame(width: 40, height: 36)
                }
                .buttonStyle(Tap(.row)).help("展开侧边栏").qa("expand")
                IconButton("search", "搜索（⌘K）") { m.modal = .search }.qa("search")
            }
        } else {
            HStack(spacing: 2) {
                Button {
                    m.navigate(.advisor)
                } label: {
                    HStack(spacing: 7) {
                        Mark(size: 23)
                        Text("LeapAshore").type(15, .semibold).tracking(-0.3)
                    }
                }.buttonStyle(.plain).padding(.leading, 8).fixedSize()
                Spacer(minLength: 0)
                IconButton("search", "搜索（⌘K）") { m.modal = .search }.qa("search")
                IconButton("sidebar", "折叠侧边栏") {
                    m.folded = true
                    m.prefs.set(true, forKey: "folded")
                }.qa("fold")
            }.frame(height: 36)
        }
    }
    private func nav(_ page: Route) -> some View {
        let selected = m.route.root == page
        return HStack(spacing: 2) {
            Button {
                if page == .materials { m.focusedMaterials = false }
                m.navigate(page)
            } label: {
                HStack(spacing: 10) {
                    Icon(page.symbol).foregroundStyle(selected ? Color.ink : Color.sub)
                    if !folded {
                        Text(page.label).lineLimit(1).fontWeight(selected ? .medium : .regular)
                        Spacer(minLength: 0)
                    }
                }.padding(.horizontal, 12).frame(maxWidth: .infinity, alignment: .leading).frame(height: 32)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: 6).fill(Color.current).matchedGeometryEffect(
                                id: "tab", in: navigation)
                        }
                    }
            }.buttonStyle(Tap(.row)).help(page.label).qa("nav-" + page.symbol)
            if page == .advisor && !selected && !folded { dockButton }
        }.animation(reduce ? nil : Motion.slide, value: m.route.root)
    }
    private var dockButton: some View {
        Button {
            m.setDock(!m.dock)
        } label: {
            Group {
                if m.advisor.running && !m.dock { ProgressView().controlSize(.mini) }
                else { Icon(m.dock ? "dockOpen" : "dock") }
            }.frame(width: 27, height: 28)
        }.buttonStyle(Tap(.row)).help("侧边顾问（⌘J）").accessibilityLabel("侧边顾问").qa("toggle-dock")
    }
}

struct SearchPanel: View {
    let m: Workspace
    @State var query = ""
    @FocusState private var focused: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Icon("search", 19)
                TextField("搜索页面、学校或项目", text: $query).textFieldStyle(.plain).font(.system(size: 16))
                    .focused($focused).onSubmit { search() }
                IconButton("close", "关闭") { m.modal = nil }
            }
            Rule()
            if !query.trim.isEmpty {
                option("schools", "在学校库中搜索「\(query.trim)」") { search() }
            }
            ForEach(
                (Route.rail + [.profile, .tiers, .portfolio, .privacy]).filter {
                    query.trim.isEmpty || $0.label.localizedCaseInsensitiveContains(query.trim)
                }, id: \.self
            ) { page in
                option(page.symbol, page.label) {
                    m.modal = nil
                    m.navigate(page)
                }
            }
            if !query.trim.isEmpty {
                ForEach(
                    m.rows.list.filter {
                        ($0.name.s + $0.school.s).localizedCaseInsensitiveContains(query.trim)
                    }.prefix(4), id: \.id.s
                ) { r in
                    option("applications", r.school.s + " · " + r.name.s) {
                        m.modal = nil
                        m.showRecord(r)
                    }
                }
            }
        }.onAppear { focused = true }
    }
    func search() {
        m.schoolRegion = ""
        m.rankBands = []
        m.schoolQuery = query.trim
        m.schoolPage = 1
        m.programPage = 1
        m.catalogSearch = []
        m.modal = nil
        m.navigate(.schools)
    }
    func option(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Icon(icon)
                Text(label).lineLimit(1)
                Spacer()
                Icon("chevron", 13)
            }.padding(8)
        }
        .buttonStyle(Tap(.row))
    }
}
