import AppKit
import SwiftUI

#if LEAP_UI_TEST
private struct TestMarker: NSViewRepresentable {
    let key: String
    final class PassThrough: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> PassThrough {
        let marker = PassThrough()
        marker.identifier = NSUserInterfaceItemIdentifier(key)
        return marker
    }
    func updateNSView(_ view: PassThrough, context: Context) {
        view.identifier = NSUserInterfaceItemIdentifier(key)
    }
}

extension View {
    func qa(_ id: String) -> some View {
        self.accessibilityIdentifier(id).background {
            if CommandLine.arguments.contains("--verify-desktop") {
                TestMarker(key: id).allowsHitTesting(false)
            }
        }
    }
}

/// Exercises actual controls in the app's own test window. Never captures the screen.
@MainActor enum WindowCheck {
    static func run() async throws {
        guard let out = ProcessInfo.processInfo.environment["LEAP_QA"], !out.isEmpty else {
            throw Problem("No test output directory")
        }
        let storage = URL(fileURLWithPath: out)
        try FileManager.default.createDirectory(at: storage, withIntermediateDirectories: true)
        let domain = "test.leapashore." + UUID().uuidString
        let prefs = UserDefaults(suiteName: domain)!
        defer { prefs.removePersistentDomain(forName: domain) }
        let model = try Workspace(
            resources: Bundle.main.resourceURL!, api: API(config: .ephemeral, readOnly: true), prefs: prefs,
            testing: true)
        let host = NSHostingView(rootView: Studio(m: model))
        let window = NSWindow(
            contentRect: NSRect(x: -12000, y: 0, width: 1320, height: 856),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.appearance = NSAppearance(named: .aqua)
        window.orderBack(nil)
        print("Evidence", storage.path)
        var checks = [String]()
        func check(_ condition: Bool, _ name: String) throws {
            guard condition else { throw Problem(name) }
            checks.append(name)
        }
        func capture(_ name: String) async throws {
            try await Task.sleep(for: .milliseconds(name.hasSuffix("-moving") ? 138 : 750))
            try render(host, name)
        }
        func render(_ host: NSView, _ name: String) throws {
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
            guard
                let pixels = NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width),
                    pixelsHigh: Int(host.bounds.height), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                    isPlanar: false,
                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
            else { throw Problem("capture") }
            host.cacheDisplay(in: host.bounds, to: pixels)
            guard let data = pixels.representation(using: .png, properties: [:]) else { throw Problem("image") }
            try data.write(to: storage.appendingPathComponent(name + ".png"))
        }
        func find(_ id: String, in view: NSView) -> NSView? {
            if view.identifier?.rawValue == id { return view }
            for part in view.subviews {
                if let value = find(id, in: part) { return value }
            }
            return nil
        }
        func click(_ id: String, in host: NSView, window: NSWindow) throws {
            guard let view = find(id, in: host) else { throw Problem("missing control " + id) }
            let point = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
            guard NSPointInRect(point, host.bounds) else { throw Problem("control offscreen " + id) }
            func event(_ type: NSEvent.EventType) -> NSEvent {
                NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            }
            // Send to the test NSWindow only. No global cursor or device event.
            NSApp.postEvent(event(.leftMouseUp), atStart: true)
            window.sendEvent(event(.leftMouseDown))
        }
        func press(_ id: String) async throws {
            try await Task.sleep(for: .milliseconds(180))
            try click(id, in: host, window: window)
            try await Task.sleep(for: .milliseconds(240))
        }

        try check(model.route == .advisor, "launch in advisor")
        try await capture("agent-home")
        guard let launcher = find("launch-miniskydive", in: host) else { throw Problem("Missing launcher") }
        let center = launcher.convert(NSPoint(x: launcher.bounds.midX, y: launcher.bounds.midY), to: nil)
        try check(abs(center.x - (236 - 14 - 12)) < 0.5 && abs(center.y - (10 + 12)) < 0.5,
            "launcher is aligned to account row at bottom right")
        try await press("launch-miniskydive")
        try check(model.skydive.visible && !model.skydive.busy && model.skydive.draft.isEmpty
            && !model.skydive.speech.active && !model.skydive.showingSettings && model.modal == nil,
            "offline independent panel starts blank without opening settings or microphone")
        guard let panel = NSApp.windows.compactMap({ $0 as? SkydivePanelWindow }).first(where: \.isVisible),
            let content = panel.contentView
        else { throw Problem("MiniSkydive did not open") }
        try render(content, "miniskydive")
        let initialFrame = panel.frame
        try check((420...490).contains(initialFrame.width) && (46...60).contains(initialFrame.height)
            && panel.styleMask.contains(.nonactivatingPanel) && !panel.styleMask.contains(.titled)
            && !panel.isOpaque && panel.level == .floating, "compact borderless floating input")
        if let screen = NSApp.mainWindow?.screen ?? NSScreen.main ?? NSScreen.screens.first {
            let ceiling = min(screen.visibleFrame.maxY, screen.frame.maxY - screen.safeAreaInsets.top)
            try check(abs(initialFrame.midX + 12000 - screen.frame.midX) <= 1
                && (8...14).contains(ceiling - initialFrame.maxY), "panel is centered below the menu bar and notch")
        }
        try check(find("skydive-input", in: content) != nil && find("skydive-mic", in: content) != nil
            && find("skydive-close", in: content) != nil, "floating bar has input, microphone and close")
        let absent = ["send", "more", "scope", "select-window", "settings", "pause", "takeover", "stop", "feedback"]
        try check(absent.allSatisfy { find("skydive-" + $0, in: content) == nil },
            "no extra controls, status text or configuration on entry")
        try click("skydive-input", in: content, window: panel)
        let focusLimit = ContinuousClock.now + .seconds(2)
        while model.skydive.editor == nil && ContinuousClock.now < focusLimit { await Task.yield() }
        guard let writer = model.skydive.editor else { throw Problem("Panel input not focused") }
        writer.insertText("independent unsent text", replacementRange: writer.selectedRange())
        let draftLimit = ContinuousClock.now + .seconds(2)
        while model.skydive.draft.isEmpty && ContinuousClock.now < draftLimit { await Task.yield() }
        try check(model.skydive.draft == "independent unsent text" && model.advisor.composer.isEmpty,
            "typing in MiniSkydive changes only the independent draft")
        try render(content, "miniskydive-typing")
        guard model.testing, model.api.readOnly, !model.skydive.screenAllowed, !model.skydive.accessibilityAllowed,
              let enter = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil,
                characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)
        else { throw Problem("Missing isolated keyboard fixture") }
        try model.skydive.settings.save(model, selection: .codex, key: "")
        await Task.yield()
        panel.sendEvent(enter)
        let enterLimit = ContinuousClock.now + .seconds(2)
        while find("skydive-feedback", in: content) == nil && ContinuousClock.now < enterLimit { await Task.yield() }
        try check(model.skydive.job == nil && !model.skydive.showingSettings && !model.skydive.note.isEmpty
            && find("skydive-feedback", in: content) != nil, "Return reaches the permission check without a send button")
        try await press("launch-miniskydive")
        try check(panel.isVisible && model.skydive.draft == "independent unsent text" && !model.skydive.busy,
            "second press locates the same idle panel")
        let beforeExpansion = panel.frame
        model.skydive.draft = "First line\nSecond line\nThird line"
        let expansionLimit = ContinuousClock.now + .seconds(2)
        while panel.frame.height <= beforeExpansion.height && ContinuousClock.now < expansionLimit { await Task.yield() }
        try check(panel.frame.height > beforeExpansion.height && panel.frame.maxY == initialFrame.maxY,
            "a multiline draft expands downward without moving the panel's top edge")
        try click("skydive-close", in: content, window: panel)
        let closingLimit = ContinuousClock.now + .seconds(2)
        while model.skydive.visible && ContinuousClock.now < closingLimit { await Task.yield() }
        try check(!model.skydive.visible && model.skydive.draft.isEmpty, "close clears idle task")
        let proposal: V = ["id": "local-check", "state": "pending", "kind": "desktop",
            "summary": "核对草稿中的两项信息，完成后告诉我结果。"]
        let card = NSHostingView(rootView: AdvisorDesktopCard(m: model, card: proposal, last: true)
            .padding(12).frame(width: 450, height: 145))
        let fixture = NSWindow(contentRect: NSRect(x: -12000, y: 0, width: 450, height: 145),
            styleMask: [.borderless], backing: .buffered, defer: false)
        fixture.isReleasedWhenClosed = false
        fixture.contentView = card
        fixture.orderBack(nil)
        let cardLimit = ContinuousClock.now + .seconds(2)
        while find("advisor-start-desktop", in: card) == nil && ContinuousClock.now < cardLimit { await Task.yield() }
        try render(card, "miniskydive-proposal")
        try check(find("advisor-start-desktop", in: card) != nil && find("skydive-settings", in: card) == nil
            && find("advisor-skydive-scope", in: card) == nil && find("skydive-select-window", in: card) == nil,
            "advisor proposal exposes a single direct start without setup controls")
        fixture.close()
        try await press("start-schools")
        try check(model.route == .schools, "browse before login")
        model.back()
        try await press("start-sample")
        try check(model.route == .overview, "open sample timeline")
        try await capture("overview-moving")
        try await capture("overview")
        try check(model.schools.list.count == 287, "school list")
        try check(model.stats.rows.list.count > 0, "demo available")
        try check(!model.schedule.drawing.stretches.list.isEmpty, "roadmap rules")
        try check(model.rules.issue == nil, "evaluate local rules")
        if let i = model.stats.next.list.firstIndex(where: { $0.kind == "materials" }) {
            try await press("next-" + String(i))
            try check(model.route == .materials, "overview action opens its checklist")
            model.picked = ""
            model.back()
        }
        try await press("fold")
        try check(model.folded, "collapse rail")
        try await press("launch-miniskydive")
        try check(model.skydive.visible && model.skydive.job == nil && !model.skydive.speech.active,
            "folded rail opens without a task or recording")
        model.skydive.reset()
        try await press("expand")
        try check(!model.folded, "expand rail")
        try await press("search")
        try check(model.modal == .search, "search panel")
        try await capture("search")
        model.modal = nil
        try await press("nav-roadmap")
        try check(model.route == .roadmap, "open roadmap")
        try await capture("roadmap")
        try await press("period-selection")
        try check(model.currentPeriod.phase.id.s == "selection", "switch phase")
        try await press("nav-materials")
        try check(model.route == .materials, "open materials")
        try await capture("materials")
        try await press("material-quote-KCL-transcript")
        try check(find("material-open", in: host) != nil, "reveal sources")
        try await press("nav-applications")
        try check(model.route == .applications, "open applications")
        try await capture("applications")
        try await press("nav-schools")
        try check(model.route == .schools, "open schools")
        try await capture("schools")
        model.schoolRegion = "英国"
        model.rankBands = [model.config.bands[0][0].s]
        try await capture("filtered")
        try check(find("clear-schools", in: host) != nil, "combined filter")
        try await press("clear-schools")
        try check(model.schoolRegion.isEmpty && model.rankBands.isEmpty, "reset school filters")
        model.schoolQuery = "伦敦国王"
        try await press("school-king-s-college-london")
        try check(model.route == .school("king-s-college-london"), "open school")
        try await capture("school")
        if let kcl = model.programs.list.first(where: { $0.slug.s.hasPrefix("king-s-") }) {
            try await press("program-" + kcl.slug.s)
            try check(model.route == .program(kcl.slug.s), "open program")
            try await capture("program")
            try await press("add-" + kcl.slug.s)
            try check(
                model.modal == .login && model.pendingProgram?.slug == kcl.slug, "guest add requires sign-in")
            try await press("modal-close")
            try check(model.pendingProgram == nil, "closing login cancels addition")
        }
        try check(model.rules.issue == nil, model.rules.issue ?? "catalog rules")
        try await press("rail-login")
        try check(model.modal == .login, "visible sidebar sign-in")
        try await capture("login")
        try check(find("email", in: host) != nil, "login form")
        try check(
            find("password", in: host) != nil && find("request-code", in: host) == nil,
            "default password sign-in")
        try await press("mode-login")
        try await capture("login-code")
        try check(
            find("request-code", in: host) != nil && find("password", in: host) == nil,
            "email sign-in without password")
        try await press("register")
        try await capture("register")
        try check(
            find("confirm-password", in: host) != nil && find("request-code", in: host) != nil,
            "register with code and password")
        try await press("return-login")
        try await press("forgot")
        try await capture("forgot")
        try check(
            find("confirm-password", in: host) != nil && find("request-code", in: host) != nil,
            "password recovery")
        try await press("return-login")
        try await press("modal-close")
        model.modal = .settings("profile")
        try await press("setting-appearance")
        try await press("theme-dark")
        try check(model.theme == "dark", "change appearance")
        try await capture("settings")
        try await press("theme-light")
        try await press("modal-close")
        try await press("toggle-dock")
        try check(model.dock, "open advisor dock")
        try await capture("dock")
        try await press("chat-expand")
        try check(model.route == .advisor, "expand advisor")
        try await capture("advisor")
        try await press("chat-prompts")
        try await press("question-0")
        try check(model.modal == nil && !model.advisor.composer.isEmpty, "choose a prompt without sending")
        let question = model.advisor.composer
        guard let editor = window.firstResponder as? NSTextView, editor.string == question else {
            throw Problem("The selected prompt did not focus the composer")
        }
        editor.insertText("请按时间排序。", replacementRange: editor.selectedRange())
        try await Task.sleep(for: .milliseconds(160))
        try check(model.advisor.composer == question + "请按时间排序。", "typing appends to the selected prompt")
        try await press("chat-send")
        try check(model.modal == .login && !model.advisor.composer.isEmpty, "keep draft on guest login")
        try await press("modal-close")
        try await press("chat-redock")
        try check(model.dock && model.route == .overview, "redock advisor")
        try await press("chat-close")
        try check(!model.dock, "close advisor")
        model.navigate(.privacy)
        try await capture("privacy")
        try check(V.resource("Privacy.json").list.count >= 6, "full privacy notice")
        model.navigate(.profile)
        try await capture("me")
        try await press("gate-login")
        try check(model.modal == .login, "guest must sign in")
        try await press("modal-close")
        window.setContentSize(.init(width: 1024, height: 700))
        model.modal = .login
        try await press("register")
        try await capture("register-narrow")
        try await press("auth-submit")
        try check(model.modal == .login, "registration form rejects empty credentials")
        try await press("modal-close")
        model.navigate(.materials)
        model.setDock(true)
        try await capture("materials-narrow")
        try check(host.bounds.width == 1024, "small viewport")
        model.navigate(.roadmap)
        try await capture("roadmap-narrow")
        model.setDock(false)
        model.theme = "dark"
        window.appearance = NSAppearance(named: .darkAqua)
        model.navigate(.overview)
        try await capture("home-dark")
        window.setContentSize(.init(width: 1320, height: 856))
        model.theme = "light"
        window.appearance = NSAppearance(named: .aqua)
        try await exerciseAccount(
            model, press: press, capture: capture, check: check, has: { find($0, in: host) != nil })
        try check(model.rules.issue == nil, model.rules.issue ?? "no rule evaluation errors")
        try V.array(checks.map { V($0) }).encoded.write(to: storage.appendingPathComponent("checks.json"))
        print("Verified", checks.count, "desktop checks")
    }
}

extension WindowCheck {
    /// Pure in-memory UI examples, paired with real HTTP tests in DesktopTests/BackendTests.swift.
    static func exerciseAccount(
        _ model: Workspace, press: (String) async throws -> Void,
        capture: (String) async throws -> Void, check: (Bool, String) throws -> Void, has: (String) -> Bool
    ) async throws {
        guard model.testing, model.api.readOnly else { throw Problem("Expected an isolated test workspace") }
        let demo = model.recordsForMap
        model.enter(["email": "panel@example.test", "id": "panel-owner"])
        model.navigate(.advisor)
        let delegatedThread = UUID().uuidString
        let receipts: V = ["owner": "panel-owner", "items": .array([
            ["conversationId": V(delegatedThread), "delegationId": "first", "status": "awaiting_result"]
        ])]
        model.prefs.set(receipts.encoded, forKey: "desktop-handoffs.panel-owner")
        model.advisor.desktop.restore(model)
        model.skydive.openDelegated(model, id: "first", thread: delegatedThread, instruction: "isolated delegation")
        try check(model.skydive.phase == .paused && !model.skydive.inOriginalThread(model),
            "late delegation in a different conversation stays paused")
        model.skydive.openDelegated(model, id: "first", thread: delegatedThread, instruction: "duplicate")
        try check(model.skydive.job?.instruction == "isolated delegation",
            "a duplicate delivery cannot replace the active instruction")
        model.advisor.thread = delegatedThread
        model.skydive.threadChanged(model)
        try check(model.skydive.phase == .paused && model.skydive.inOriginalThread(model),
            "opening the original conversation requires explicit resume")
        model.navigate(.overview)
        try check(!model.skydive.inOriginalThread(model) && model.skydive.phase == .paused,
            "a delegated job cannot resume on another page")
        model.navigate(.advisor)
        model.skydive.pause(manual: true)
        try check(model.skydive.phase == .manual, "manual takeover state")
        model.advisor.startFresh(model)
        try check(model.skydive.phase == .paused && !model.skydive.inOriginalThread(model),
            "switching conversations synchronously pauses delegated work")
        model.enter(["email": "applicant@example.test"])
        try check(!model.skydive.visible && model.skydive.job == nil && !model.skydive.busy,
            "switching accounts dismisses the previous local task")
        model.navigate(.advisor)
        model.displayName = String(repeating: "测试长名称", count: 12)
        model.advisor.composer = "未发送的顾问信息"
        try await press("launch-miniskydive")
        try check(model.skydive.visible && model.skydive.draft.isEmpty && model.skydive.job == nil
            && model.advisor.composer == "未发送的顾问信息", "long name and advisor draft cannot affect independent start")
        model.skydive.reset()
        model.displayName = ""
        model.advisor.composer = ""
        model.recompute()
        try await capture("agent-empty")
        try await press("start-add")
        try check(model.modal == .editor(nil), "add first application from agent")
        try await press("modal-close")
        try await checkFocus(model, press: press, capture: capture, check: check)
        model.profile = model.config.empty.with([
            "educationLevel": "本科", "schoolOrigin": "国内", "schoolName": "北京大学", "domesticTier": "985",
            "gpaScale": 100, "gpaScore": 85, "major": "计算机科学", "englishScore": "IELTS 7.0",
            "targetField": "计算机与数据",
            "targetDegree": "授课型硕士", "annualBudgetCny": 400000, "intake": "2027 S2", "version": 3,
        ])
        model.rows = .array(
            demo.list.enumerated().map { i, r in
                r.with(["id": V("test-\(i)"), "version": "only-in-memory", "status": "applying"])
            })
        model.files = [
            [
                "id": "test-file", "kind": "cv", "title": "示例简历", "status": "archived",
                "currentVersion": [
                    "id": "file-v1", "versionNo": 1, "mimeType": "application/pdf", "filename": "sample.pdf",
                    "byteSize": 74000,
                ],
            ]
        ]
        model.lastSync = Date()
        model.recompute()
        try check(model.backgroundReady, "profile complete")
        try check(
            model.rules("institutionHits", "北京大学").list.contains { $0.tier == "985" },
            "institution matches directory")
        model.navigate(.profile)
        try await capture("account")
        model.modal = .settings("profile")
        try await capture("nickname")
        try check(has("nickname") && has("identity-save"), "profile editor")
        try await press("setting-account")
        try await capture("security")
        try await press("set-password")
        try await capture("set-password")
        try check(has("confirm-password") && has("request-code"), "legacy account can set a password")
        try await press("modal-close")
        try await press("edit-profile")
        try check(model.modal == .profile, "open background form")
        try await capture("profile-edit")
        try await press("modal-close")
        let added = model.rows[0]
        model.addition = CatalogNotice(program: [:], record: added, created: true)
        try await capture("added")
        try await press("add-visit")
        try check(
            model.picked == added.id.s && model.addition == nil && model.route == .applications,
            "jump to added record")
        try await capture("records")
        model.modal = .statusChange(added.id.s, "submitted")
        try await press("status-adopt")
        try check(
            model.modal == nil && model.rows[0].status == added.status, "take remote status without writing")
        try await press("new-record")
        try check(model.modal == .editor(nil), "add record")
        try await capture("new-record")
        try await press("modal-close")
        model.modal = .editor("test-0")
        try await capture("record-edit")
        try await press("modal-close")
        model.navigate(.tiers)
        try await capture("tiers")
        try check(
            !model.rules("evaluatePrograms", model.profile, model.programs).tiers.obj.isEmpty,
            "tier calculation")
        let course = model.rules("programViews", model.programs)[0]
        model.choose(course, band: "保", manual: true)
        try check(
            model.dirty && model.choices.list.count == 1 && model.saved.list.isEmpty, "isolate portfolio draft")
        try await press("to-portfolio")
        try await press("primary-" + course.slug.s)
        try check(model.choices[0].isPrimary.flag, "set primary")
        try await capture("portfolio")
        model.discardChoices()
        try check(model.choices.list.isEmpty, "discard draft")
        model.navigate(.profile)
        try await press("upload")
        try check(model.modal == .file(task: nil, version: nil), "file chooser only on explicit request")
        try await capture("file")
        try await press("modal-close")
        model.advisor.composer = ""
        model.navigate(.advisor)
        model.modal = .review
        try await capture("review")
        try await press("modal-close")
        var turn = model.rules("newTurn", "sample-turn", "检查这份申请，需要我确认吗？")
        let events: [V] = [
            ["type": "step", "id": "review", "name": "read_application", "title": "读取申请", "status": "running"],
            [
                "type": "step", "id": "review", "status": "done", "ms": 920,
                "args": [["label": "申请", "value": "示例项目"]],
            ],
            [
                "type": "citations", "gate": "pass",
                "citations": [
                    ["n": 1, "url": "https://example.org/", "program": "示例项目", "title": "原文", "status": "待核验"]
                ],
            ],
            ["type": "token", "text": "**核对结果** [1]\n\n- 请确认申请状态。\n- 日期以项目官网为准。"],
            [
                "type": "confirm", "id": "sample", "stepId": "write",
                "target": ["school": "示例院校", "program": "示例项目"], "summary": "更改状态",
                "changes": [["label": "申请状态", "before": "准备中", "after": "已提交"]],
            ],
        ]
        for event in events { turn = try model.rules.apply("applyEvent", [turn, event]) }
        model.advisor.turns = [model.rules("finishTurn", turn)]
        try check(model.advisor.turns[0].state.s == "waiting", "wait for explicit advisor confirmation")
        try await capture("advisor-confirm")
        try await press("chat-new")
        try check(model.advisor.turns.isEmpty, "start fresh conversation")
        model.advisor.composer = "仅属于这位用户的未发问题"
        model.leaveAccount()
        try check(
            !model.signedIn && model.files.list.isEmpty && model.profile.obj.isEmpty && !model.draft.present
                && model.advisor.composer.isEmpty && model.advisor.turns.isEmpty,
            "clear private state")
    }
}

extension WindowCheck {
    static func checkFocus(
        _ model: Workspace, press: (String) async throws -> Void,
        capture: (String) async throws -> Void, check: (Bool, String) throws -> Void
    ) async throws {
        let saved = model.rows
        let open: V = [
            "id": "local-due", "school": "南湾大学", "name": "数据科学硕士", "status": "applying",
            "version": "test", "deadline": V(model.today), "materials": [],
            "customMaterials": [
                ["id": "c-1", "label": "成绩单", "done": true],
                ["id": "c-2", "label": "简历", "done": true],
                ["id": "c-3", "label": "个人陈述", "done": false],
            ], "materialsDone": 2, "materialsTotal": 3, "materialsReady": false,
        ]
        let schools = ["东川大学", "海桥大学", "星洲大学"]
        let undated = schools.enumerated().map { i, name in
            open.with(["id": V("other-\(i)"), "school": V(name), "deadline": .null])
        }
        model.rows = .array(undated + [open])
        model.advisor.composer = "保留草稿"
        model.recompute()
        try check(model.stats.next[0].row.record.id == open.id, "due today before unknown dates")
        try await capture("agent-urgent")
        try await press("agent-task-0")
        try check(model.picked == open.id.s && model.route == .advisor, "today opens its own project")
        try await capture("agent-details")
        try await press("dismiss-project")
        try check(model.picked.isEmpty && model.advisor.composer == "保留草稿", "retain draft on close")
        model.advisor.composer = ""
        let ask = model.rules("newTurn", "previous", "我怎样跟踪进度？")
        let reply = model.rules("applyEvent", ask, ["type": "token", "text": "在总览里可以查看申请时间表。"])
        model.advisor.turns = [model.rules("finishTurn", reply)]
        try await capture("agent-history")
        try await press("chat-task")
        try check(model.picked == open.id.s && model.advisor.turns.count == 1, "urgent task with existing history")
        try await press("inspector-ask")
        try check(model.advisor.composer.contains("数据科学硕士") && !model.advisor.running, "project question is editable")
        try await press("dismiss-project")
        let unsent = model.advisor.composer
        let previousThread = model.advisor.thread
        try await press("chat-new")
        try check(
            model.advisor.thread != previousThread && model.advisor.turns.isEmpty
                && model.advisor.composer == unsent, "retain unsent question in new conversation")
        model.navigate(.materials)
        model.picked = open.id.s
        model.focusedMaterials = true
        model.navigate(.advisor)
        try check(model.picked.isEmpty && model.advisor.composer == unsent, "return to input without opening old checklist")
        model.focusedMaterials = false
        let unavailable = model.rules("applyEvent", ask, [
            "type": "error", "code": "not_configured", "message": "CHAT_API_KEY",
        ])
        model.advisor.turns = [model.rules("finishTurn", unavailable)]
        try await press("advisor-browse")
        try check(
            model.route == .schools && model.advisor.composer == unsent
                && !unavailable.blocks[0].message.s.contains("CHAT_API_KEY"), "use catalogue while advisor unavailable")
        model.navigate(.advisor)
        model.advisor.reset()
        model.rows = saved
        model.recompute()
    }
}
#else
extension View {
    func qa(_ id: String) -> some View { accessibilityIdentifier(id) }
}
#endif
