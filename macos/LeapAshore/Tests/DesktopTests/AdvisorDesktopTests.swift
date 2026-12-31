import XCTest
@testable import LeapAshoreDesktop

final class AdvisorDesktopTests: XCTestCase {
    @MainActor func testReconcileRequiresConfirmedDeletionAndPreservesUnreportedTask() throws {
        let root = try XCTUnwrap(ProcessInfo.processInfo.environment["LEAP_TEST_ASSETS"])
        let domain = "desktop.remove." + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { prefs.removePersistentDomain(forName: domain) }
        let m = try Workspace(resources: URL(fileURLWithPath: root), api: API(config: .ephemeral, readOnly: true),
                              prefs: prefs, testing: true)
        m.enter(["email": "first@example.test", "id": "first"])
        let chat = m.advisor
        let thread = chat.thread
        let proposal: V = ["conversationId": V(thread), "delegationId": "first-id", "status": "proposed",
                           "summary": "仅核对", "stepId": "check-step"]
        let active = proposal.with(["status": "awaiting_result"])
        let update: V = ["accountId": "first", "items": .array([active]), "removedConversations": [V(thread)]]
        chat.composer = "keep this draft"
        chat.desktop.applyRefresh(m, response: update, known: [thread])
        XCTAssertFalse(chat.desktop.canDelete(m, thread: thread))
        XCTAssertEqual(chat.thread, thread)
        XCTAssertTrue(chat.desktop.waiting(thread))
        let terminal = proposal.with(["status": "result_received", "outcome": "completed", "result": "已核对"])
        chat.desktop.applyRefresh(m, response: ["accountId": "first", "items": .array([terminal])], known: [thread])
        XCTAssertTrue(chat.desktop.canDelete(m, thread: thread))
        chat.save(m)
        let deleted = update.with(["items": .array([])])
        chat.desktop.applyRefresh(m, response: deleted.with(["accountId": "other"]), known: [thread])
        XCTAssertEqual(chat.thread, thread)
        XCTAssertEqual(chat.composer, "keep this draft")
        chat.desktop.applyRefresh(m, response: deleted, known: [thread])
        XCTAssertNotEqual(chat.thread, thread)
        XCTAssertTrue(chat.composer.isEmpty)
        XCTAssertNil(prefs.data(forKey: "advisor.history"))
        XCTAssertNil(chat.desktop.receipt("first-id"))
    }
    @MainActor func testPendingProposalSurvivesSwitchAndHasNoExecutionAuthority() throws {
        let root = try XCTUnwrap(ProcessInfo.processInfo.environment["LEAP_TEST_ASSETS"])
        let domain = "desktop.proposals." + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { prefs.removePersistentDomain(forName: domain) }
        let m = try Workspace(resources: URL(fileURLWithPath: root), api: API(config: .ephemeral, readOnly: true),
                              prefs: prefs, testing: true)
        m.enter(["email": "first@example.test", "id": "first"])
        let chat = m.advisor
        let id = chat.thread
        let event: V = ["type": "confirm", "kind": "desktop", "id": "synthetic-card",
                        "stepId": "tool-1", "summary": "仅看指定草稿。"]
        let turn = m.rules("newTurn", "t", "请核对草稿")
        chat.turns = [m.rules("finishTurn", m.rules("applyEvent", turn, event))]
        chat.save(m)
        chat.composer = "未发出的修正"
        chat.startFresh(m)
        let proposal = try XCTUnwrap(chat.desktop.receipt("synthetic-card"))
        XCTAssertEqual(proposal.status, "proposed")
        XCTAssertTrue(chat.composer.isEmpty)
        XCTAssertFalse(chat.desktop.waiting(id))
        chat.composer = "另一段对话"
        chat.desktop.select(m, item: proposal)
        XCTAssertEqual(chat.thread, id)
        XCTAssertEqual(chat.turns.last?.blocks.list.last?.state, "pending")
        XCTAssertEqual(chat.composer, "未发出的修正")
        XCTAssertNil(m.skydive.job)
        chat.desktop.returnToConversation(m)
        XCTAssertNotEqual(chat.thread, id)
        XCTAssertEqual(chat.composer, "另一段对话")
        chat.desktop.select(m, item: proposal)
        chat.turns = []
        let fallback = try XCTUnwrap(chat.desktop.missingCard(chat))
        XCTAssertEqual(fallback.summary, event.summary)
        XCTAssertEqual(fallback.state, "pending")
        XCTAssertEqual(fallback.stepId, event.stepId)
        XCTAssertNil(m.skydive.job)
        m.enter(["email": "other@example.test", "id": "other"])
        XCTAssertNil(chat.desktop.receipt("synthetic-card"))
        chat.desktop.select(m, item: proposal)
        XCTAssertNotEqual(chat.thread, id)
        XCTAssertTrue(chat.composer.isEmpty)
        XCTAssertNil(m.skydive.job)
    }
}
