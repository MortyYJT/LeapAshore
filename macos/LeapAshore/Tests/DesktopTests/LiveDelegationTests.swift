import AppKit
import ScreenCaptureKit
import XCTest
@testable import LeapAshoreDesktop

#if DEBUG && LEAP_LIVE_CHECKS
/// Opt-in only. Use the real advisor graph on a disposable loopback API and the user's selected subscription.
/// Both the API and window must be isolated before a model request may be made.
final class LiveDelegationTests: XCTestCase {
    @MainActor func testRealAdvisorHandoff() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["LEAP_LIVE_CODEX"] == "1", let id = UInt32(env["LEAP_LIVE_FORM"] ?? ""),
              let port = UInt16(env["LEAP_TEST_PORT"] ?? ""), let mail = env["LEAP_TEST_MAIL"],
              let assets = env["LEAP_TEST_ASSETS"], CGPreflightScreenCaptureAccess(), AXIsProcessTrusted() else {
            return XCTFail("Missing test fixture, opt-in or system permissions")
        }
        _ = NSApplication.shared
        let draft = try await LiveDraftForm(windowID: id)
        SkydiveCanvas.fixtureProcess = draft.window.owningApplication?.processID
        defer { SkydiveCanvas.fixtureProcess = nil }
        try draft.requireCoveredDesktop()
        SkydiveDesktop.checkTestScene = { try draft.requireCoveredDesktop() }
        defer { SkydiveDesktop.checkTestScene = nil }
        let window = draft.window
        let domain = "desktop.live." + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: domain))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(domain)
        defer {
            prefs.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: folder)
        }
        let root = URL(fileURLWithPath: assets)
        let engine = SkydiveEngine(testResources: root, testFolder: folder)
        let panel = SkydiveState(engine: engine)
        defer { panel.reset() }
        let api = API(testPort: port)
        let m = try Workspace(resources: root, api: api, prefs: prefs, testing: true, skydive: panel)
        let email = "local-delegation@example.test"
        try await api.send("auth/code", "POST", ["email": V(email)])
        let inbox = try String(contentsOfFile: mail, encoding: .utf8).split(whereSeparator: \.isWhitespace)
        XCTAssertEqual(String(inbox.dropLast().last ?? ""), email)
        try await m.login(email, try XCTUnwrap(inbox.last).description)
        let chat = m.advisor
        chat.desktop.useSubscription(true, in: m)
        let thread = chat.thread
        let expected = String(UUID().uuidString.prefix(8))
        let save = env["LEAP_LIVE_SAVE"] == "1"
        let end = save ? "核对后请保存草稿一次，确认保存成功就停下，绝对不要提交。" : "核对填写后停下，不保存也不提交。"
        chat.send(m, message: "请替我在 Mac 上打开着的申请草稿窗口填写 Notes 一栏，内容是 \(expected)。保持其他字段不变。" + end)
        await chat.task?.value
        guard let card = chat.turns.last?.blocks.list.last(where: { $0.kind == "desktop" && $0.state == "pending" }),
              card.summary.s.contains(expected) else {
            return XCTFail("No matching proposal: \(String(describing: chat.turns.last?.blocks))")
        }
        print("Independent advisor proposal:", card.summary.s)
        XCTAssertNil(panel.job)
        let before = try await api.get("advisor/desktop")
        XCTAssertTrue(before.items.list.isEmpty)
        panel.prepare(m)
        try panel.settings.save(m, selection: .codex, key: "")
        guard panel.readyForDelegation else { return XCTFail("Delegation cannot start") }
        await chat.desktop.decide(m, card: card, start: true)
        guard panel.phase == .running, let item = chat.desktop.receipt(card.id.s) else {
            return XCTFail("Did not start: \(panel.note) \(m.errorMessage ?? "")")
        }
        XCTAssertEqual(item.status, "awaiting_result")
        let publicView = try await api.get("advisor/desktop")
        let pending = try XCTUnwrap(publicView.items.list.first)
        XCTAssertEqual(pending.status, "awaiting_result")
        XCTAssertFalse(pending.summary.present)
        chat.startFresh(m)
        XCTAssertNotEqual(chat.thread, thread)
        XCTAssertEqual(panel.phase, .paused)
        panel.submit(m)
        XCTAssertEqual(panel.phase, .paused)
        chat.desktop.select(m, item: item)
        XCTAssertEqual(chat.thread, thread)
        XCTAssertEqual(panel.phase, .paused)
        // Exercise an explicitly directed question. A request for clarification is not a resume.
        let answer = try await chat.askDesktop(m, id: card.id.s, thread: thread,
                                                question: "请核对原话，Notes 一栏的编号是什么？")
        XCTAssertTrue(answer.contains(expected))
        XCTAssertEqual(panel.phase, .paused)
        XCTAssertTrue(chat.desktop.waiting(thread))
        print("Paused on switch. Returned to original conversation. Confirming resume.")
        panel.submit(m)
        let deadline = ContinuousClock.now + .seconds(300)
        var previous = ""
        while [.running, .reporting].contains(panel.phase) && ContinuousClock.now < deadline {
            if panel.note != previous {
                previous = panel.note
                print("Progress:", previous)
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        try draft.assertOnlyChanged(.notes, to: expected, savingOnce: save)
        guard panel.phase == .finished else { return XCTFail("Unexpected pause: \(panel.note) \(panel.question)") }
        let result = try await api.get("advisor/desktop")
        let receipt = try XCTUnwrap(result.items.list.first)
        XCTAssertEqual(receipt.delegationId, card.id)
        XCTAssertEqual(receipt.conversationId, V(thread))
        XCTAssertEqual(receipt.status, "result_received")
        XCTAssertEqual(receipt.outcome, "completed")
        XCTAssertFalse(receipt.result.s.contains(expected))
        XCTAssertFalse(receipt.summary.present)
        XCTAssertTrue(chat.desktop.outbox.isEmpty)
        XCTAssertEqual(chat.desktop.receipt(card.id.s)?.result, receipt.result)
        let target = try SkydiveTarget(window)
        try await target.activate()
        XCTAssertEqual(try target.readFocused(), expected)
        print("Verified draft and original-thread receipt:", expected, receipt.result.s)
    }
}
#endif
