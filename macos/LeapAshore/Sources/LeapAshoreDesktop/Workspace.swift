import Observation
import SwiftUI

enum Route: Hashable {
    case overview, roadmap, applications, materials, schools
    case school(String)
    case program(String)
    case advisor, profile, portfolio, tiers, privacy, admin
    case source(String)
    case unsubscribe(String)
    static let rail: [Route] = [.advisor, .overview, .applications, .materials, .roadmap, .schools]
    var root: Route {
        switch self {
        case .school, .program: return .schools
        case .portfolio, .tiers: return .applications
        case .source: return .admin
        default: return self
        }
    }
    var label: String {
        switch self {
        case .overview: return "总览"
        case .roadmap: return "申请路线图"
        case .applications: return "我的申请"
        case .materials: return "材料"
        case .schools: return "学校库"
        case .advisor: return "AI 顾问"
        case .profile: return "申请背景与资料"
        case .portfolio: return "选校组合"
        case .tiers: return "分档结果"
        case .privacy: return "隐私政策"
        case .school: return "学校详情"
        case .program: return "项目详情"
        case .admin: return "管理"
        case .source: return "来源核验"
        case .unsubscribe: return "退订邮件提醒"
        }
    }
    var symbol: String {
        switch root {
        case .overview: return "overview"
        case .roadmap: return "roadmap"
        case .applications: return "applications"
        case .materials: return "materials"
        case .schools: return "schools"
        case .advisor: return "advisor"
        default: return "profile"
        }
    }
}

enum Modal: Hashable, Identifiable {
    case login, search
    case settings(String)
    case editor(String?)
    case profile
    case document(String)
    case statusChange(String, String)
    case file(task: String?, version: String?)
    case review
    case adminGap(String)
    case removal(String)
    var id: Self { self }
}
@MainActor @Observable final class Workspace {
    let rules: Rules
    let api: API
    let config: V
    let prefs: UserDefaults
    let testing: Bool
    var route: Route = .advisor {
        didSet {
            if oldValue == .advisor, route != .advisor { skydive.threadChanged(self) }
        }
    }
    var history: [Route] = []
    var future: [Route] = []
    var modal: Modal? {
        didSet {
            if modal != .login {
                pendingProgram = nil
                pendingNewApplication = false
            }
        }
    }
    var pendingProgram: V?
    var pendingNewApplication = false
    var focusedMaterials = false
    var focusAdvisor = 0
    var addition: CatalogNotice?
    var addingSlug = ""
    var folded = false
    var dock = false
    var theme = "system" { didSet { prefs.set(theme, forKey: "appearance") } }
    var accessVersion = 2
    var displayName = ""
    var avatar: Data?
    var picked = ""
    var selectedPhase = ""
    var schoolQuery = ""
    var schoolRegion = ""
    var rankBands = Set<String>()
    var schoolPage = 1
    var programPage = 1
    var catalogSearch: V = []
    var searchLimited = false
    var profile: V = [:]
    var tasks: V = .null
    var rows: V = []
    var files: V = []
    var saved: V = []
    var draft: V = .null
    var draftBase: V = .null
    var recordsForMap: V = []
    var admin = false
    var adminRefresh = 0
    var account: V = .null
    var signedIn: Bool { !account.email.s.isEmpty }
    var today = String.today
    var stats: V = [:]
    var schedule: V = [:]
    var materials: V = [:]
    var programs: V = []
    var universities: V = []
    var schools: V = []
    var advisor = AdvisorState()
    let skydive: SkydiveState
    var hasModelKey = false
    var isRefreshing = false
    var saving = false
    var loaded = false
    var errorMessage: String?
    var offline = false
    var partial: [String: String] = [:]
    var message: String?
    var lastSync: Date?
    var sessionID = UUID()
    var changedID = ""
    var revision = 0
    private var dismissal: Task<Void, Never>?
    private var initialized = false
    var colorScheme: ColorScheme? { theme == "light" ? .light : theme == "dark" ? .dark : nil }
    var blocked: Bool { saving || isRefreshing }
    var owner: String { account.email.s.lowercased() }
    var identity: String {
        signedIn ? (displayName.trim.isEmpty ? "申请者" : displayName) : displayName.trim.nonempty ?? "未登录"
    }
    var rankQuery: V { ["region": V(schoolRegion), "qs": V(rankBands.sorted().joined(separator: ","))] }
    var enrollment: V { signedIn ? profile.intake : V("\(schedule.year.n) S2") }
    var currentPeriod: V {
        let choices = schedule.drawing.stretches.list
        return choices.first(where: { $0.phase.id.s == selectedPhase }) ?? choices.first(where: {
            $0.phase.id == schedule.current
        }) ?? choices.first ?? .null
    }

    init(resources: URL, api: API = API(), prefs: UserDefaults = .standard, testing: Bool = false,
         skydive: SkydiveState? = nil) throws {
        let rules = try Rules(resources)
        self.rules = rules
        self.api = api
        self.prefs = prefs
        self.testing = testing
        self.skydive = skydive ?? SkydiveState()
        self.config = try rules.apply("constants", [])
        theme = prefs.string(forKey: "appearance") ?? "system"
        displayName = prefs.string(forKey: "name.") ?? ""
        avatar = prefs.data(forKey: "avatar.")
        folded = prefs.bool(forKey: "folded")
        dock = prefs.object(forKey: "dock") as? Bool ?? false
        programs = V.resource("ProgramsFallback.json", resources)
        universities = V.resource("SchoolsFallback.json", resources)
        schools = rules("universityList", universities, [:])
        populateDemo()
    }
    func populateDemo() {
        let entry = rules("sample", programs, V(today))
        rows = entry.rows
        recordsForMap = entry.lines
        recompute()
    }
    func recompute() {
        if signedIn { recordsForMap = rows }
        let day = V(today)
        stats = rules("dashboard", day, rows)
        schedule = rules("plan", day, rows, profile, tasks, V(!signedIn))
        materials = rules("board", recordsForMap, .array(signedIn ? [] : rows.list.map { $0.id }), 1000)
        if !picked.isEmpty && !(rows.list + recordsForMap.list).contains(where: { $0.id.s == picked }) {
            picked = ""
        }
        revision += 1
    }
    func start(width: CGFloat) async {
        guard !initialized else { return }
        initialized = true
        if prefs.object(forKey: "dock") == nil { dock = width >= 1440 }
        await refresh()
    }
    func navigate(_ target: Route) {
        if target != route {
            if target == .advisor { picked = "" }
            history.append(route)
            if history.count > 80 { history.removeFirst() }
            future.removeAll()
            route = target
        }
    }
    func back() {
        if let page = history.popLast() {
            future.append(route)
            route = page
        }
    }
    func forward() {
        if let page = future.popLast() {
            history.append(route)
            route = page
        }
    }
    func setDock(_ open: Bool) {
        dock = open
        prefs.set(open, forKey: "dock")
    }
    func ask(_ text: String) {
        guard !text.trim.isEmpty else { return }
        let next = rules("appendAdvisorQuestion", V(advisor.composer), V(text))
        guard next.present else {
            toast("加上这条问题会超过 2,000 字。原来的草稿已保留。")
            return
        }
        advisor.composer = next.s
        if route != .advisor { setDock(true) }
        focusAdvisor += 1
    }
    func startApplication() {
        if signedIn { modal = .editor(nil) }
        else {
            pendingNewApplication = true
            modal = .login
        }
    }
    func gate(_ perform: () -> Void) {
        if signedIn { perform() } else { modal = .login }
    }
    func showRecord(_ record: V) {
        if signedIn {
            modal = .editor(record.id.s)
        } else if !record.programId.s.isEmpty {
            navigate(.program(record.programId.s))
        } else {
            modal = .login
        }
    }
    func item(_ id: String) -> V { rows.list.first(where: { $0.id.s == id }) ?? .null }
    func mark(_ id: String) { picked = picked == id ? "" : id }
    func status(_ key: String) -> String { config.statuses.list.first { $0[0].s == key }?[1].s ?? key }
    func toast(_ value: String) {
        dismissal?.cancel()
        message = value
        dismissal = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3.2))
            if !Task.isCancelled { self?.message = nil }
        }
    }
    func report(_ error: Error) {
        if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
        if (error as? Problem)?.status == 401 && signedIn {
            leaveAccount()
            modal = .login
        }
        errorMessage = error.localizedDescription
    }
    func clearPrivate() {
        skydive.reset()
        sessionID = UUID()
        advisor.reset()
        admin = false
        dismissal?.cancel()
        message = nil
        errorMessage = nil
        pendingProgram = nil
        addition = nil
        addingSlug = ""
        partial.removeAll()
        profile = [:]
        tasks = .null
        rows = []
        files = []
        saved = []
        draft = .null
        draftBase = .null
        picked = ""
        focusedMaterials = false
        selectedPhase = ""
        changedID = ""
        lastSync = nil
        displayName = ""
        avatar = nil
        hasModelKey = false
        recordsForMap = []
        stats = [:]
        schedule = [:]
        materials = [:]
        if signedIn {
            schoolQuery = ""
            schoolRegion = ""
            rankBands = []
            schoolPage = 1
            programPage = 1
            catalogSearch = []
            searchLimited = false
        }
        history.removeAll()
        future.removeAll()
        route = .advisor
        modal = nil
    }
    func leaveAccount() {
        let old = owner
        if !old.isEmpty {
            advisor.discard(self)
            if hasModelKey && !testing && !KeyStore.remove(old) { errorMessage = "未能清除本机密钥。请在钥匙串访问中检查。" }
            prefs.removeObject(forKey: "key." + old)
            prefs.removeObject(forKey: "provider." + old)
        }
        clearPrivate()
        account = .null
        displayName = prefs.string(forKey: "name.") ?? ""
        avatar = prefs.data(forKey: "avatar.")
        api.clearSession()
        populateDemo()
    }
    func enter(_ verified: V) {
        guard !verified.email.s.isEmpty else { return }
        if verified.email.s.lowercased() != owner || (signedIn && verified.id != account.id) {
            let target: Route = signedIn ? .advisor : route
            let composer = signedIn ? "" : advisor.composer
            clearPrivate()
            account = verified
            route = target
            advisor.restore(self)
            if !composer.isEmpty { advisor.composer = composer }
            hasModelKey = testing ? false : prefs.bool(forKey: "key.\(owner)")
        } else {
            guard verified.profileVersion.n >= account.profileVersion.n else { return }
            account = verified
        }
        loadIdentity()
    }
    func login(
        _ email: String, _ code: String = "", method: LoginMethod = .legacy, password: String = ""
    ) async throws {
        guard !saving else { throw Problem("请等待当前操作完成。") }
        saving = true
        defer { saving = false }
        let request = try method.request(email: email, code: code, password: password)
        let auth = try await api.send(request.path, "POST", request.body)
        let me = try await api.get("auth/me")
        accessVersion = me.authVersion.n
        guard me.authEnabled.flag, me.account.email.s.lowercased() == email.lowercased(),
            me.account.email == auth.account.email, me.account.id == auth.account.id
        else {
            api.clearSession()
            throw Problem("账号核对失败，请重新登录。")
        }
        let followUp = modal == .login ? pendingProgram : nil
        let openNew = modal == .login && pendingNewApplication
        enter(me.account)
        modal = nil
        offline = false
        await loadPrivate()
        guard signedIn else { return }
        if let program = followUp {
            saving = false
            await requestProgram(program)
        } else if openNew {
            modal = .editor(nil)
        } else {
            toast("已登录")
        }
    }
    func signOut(remove: Bool = false) async throws {
        guard signedIn, !saving else { return }
        skydive.speech.cancel()
        skydive.pause("退出账号前已暂停本机操作。")
        saving = true
        defer { saving = false }
        var clearedVisionKey = true
        if remove {
            try await api.send("auth/account", "DELETE", ["email": account.email])
            clearedVisionKey = SkydiveSettings.deleteAccount(self)
            advisor.desktop.deleteAccount(self)
            prefs.removeObject(forKey: "name." + owner)
            prefs.removeObject(forKey: "avatar." + owner)
        } else {
            try await api.send("auth/logout")
        }
        leaveAccount()
        if !clearedVisionKey { errorMessage = "账号已删除，但视觉密钥未能清除，请在钥匙串访问中检查。" }
        toast(remove ? "账号已删除" : "已退出登录")
    }
    func refresh() async {
        guard !blocked else { return }
        isRefreshing = true
        today = String.today
        let previous = sessionID
        defer {
            isRefreshing = false
            loaded = true
        }
        async let schoolsReply = try? api.get("universities")
        do {
            let me = try await api.get("auth/me")
            guard previous == sessionID else { return }
            offline = false
            accessVersion = me.authVersion.n
            if me.authEnabled.flag && !me.account.email.s.isEmpty {
                enter(me.account)
                await loadPrivate()
            } else {
                if signedIn { leaveAccount() }
                await refreshDemo()
            }
        } catch {
            if previous == sessionID { offline = true }
        }
        if let result = await schoolsReply, result.isList, !result.list.isEmpty {
            universities = result
            schools = rules("universityList", result, [:])
        }
    }
    func refreshDemo() async {
        guard !signedIn else { return }
        do {
            let ids = config.demo.list.map(\.s).joined(separator: ",")
            var items = try await api.get("programs", ["ids": ids])
            if rules("sample", items, V(today)).needsMore.flag {
                let fields = [
                    "provider": config.providers.list.map(\.s).joined(separator: ","), "q": "Comput",
                    "has_requirements": "true", "limit": "100",
                ]
                if let more = try? await api.get("programs", fields) {
                    items = .array(items.list + more.list)
                }
            }
            guard !signedIn else { return }
            if items.isList {
                programs = items
                populateDemo()
            }
        } catch { offline = true }
    }
    func loadPrivate() async {
        guard signedIn else { return }
        let stamp = sessionID
        async let adminIdentity = try? api.get("admin/me")
        let paths = ["profile", "application-records", "roadmap", "documents", "applications"]
        var pending = [String: String]()
        var data = [String: V]()
        await withTaskGroup(of: (String, V?, String?, Int).self) { group in
            for path in paths {
                group.addTask { [api] in
                    do { return (path, try await api.get(path), nil, 200) } catch {
                        return (path, nil, error.localizedDescription, (error as? Problem)?.status ?? 0)
                    }
                }
            }
            for await (key, value, err, status) in group {
                if status == 401 { pending["auth"] = "账号登录已失效。" }
                if let err { pending[key] = err }
                if let value { data[key] = value }
            }
        }
        let identity = await adminIdentity
        guard sessionID == stamp, signedIn else { return }
        admin = identity?.email.s.lowercased() == owner && identity?.role.s == "admin"
        if let issue = pending["auth"] {
            leaveAccount()
            errorMessage = issue
            return
        }
        if let p = data["profile"] { profile = config.empty.with(p.obj) }
        if let r = data["application-records"] { rows = r }
        if let t = data["roadmap"] { tasks = t }
        if let f = data["documents"] { files = f }
        if let p = data["applications"] { saved = p }
        partial = pending
        recompute()
        if pending.isEmpty { lastSync = Date() }
    }
}
