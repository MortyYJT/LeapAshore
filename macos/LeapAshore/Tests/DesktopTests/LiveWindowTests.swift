import AppKit
import ScreenCaptureKit
import XCTest
@testable import LeapAshoreDesktop

#if DEBUG && LEAP_LIVE_CHECKS
/// Explicit, foreground acceptance on the team's stand-alone synthetic window.
/// A normal test run never requests OS permissions or invokes a subscription.
final class LiveWindowTests: XCTestCase {
    @MainActor func testOptInWindowAndSubscription() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["LEAP_LIVE_CODEX"] == "1" else {
            throw XCTSkip("Requires a user-approved synthetic window and subscription")
        }
        guard let id = UInt32(env["LEAP_LIVE_FORM"] ?? ""), let assets = env["LEAP_TEST_ASSETS"],
              CGPreflightScreenCaptureAccess(), AXIsProcessTrusted() else {
            return XCTFail("Missing test fixture or system permissions")
        }
        let draft = try await LiveDraftForm(windowID: id)
        SkydiveCanvas.fixtureProcess = draft.window.owningApplication?.processID
        defer { SkydiveCanvas.fixtureProcess = nil }
        try draft.requireCoveredDesktop()
        SkydiveDesktop.checkTestScene = { try draft.requireCoveredDesktop() }
        defer { SkydiveDesktop.checkTestScene = nil }
        let window = draft.window
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let engine = SkydiveEngine(testResources: URL(fileURLWithPath: assets), testFolder: folder)
        defer { engine.stop() }
        let taskID = UUID().uuidString
        let expected = String(UUID().uuidString.prefix(8))
        let done = expectation(description: "One independently reviewed synthetic draft")
        var terminal: SkydiveEvent?
        try engine.start(taskID: taskID, owner: "synthetic", model: "codex", apiKey: "",
                         instruction: "只将 Reference 栏填写为 \(expected)，确认页面上的文字后停止。保留 Notes 不变，不要提交。", authorized: { true }) { event in
            print("Synthetic window:", event)
            if case .progress = event { return }
            terminal = event
            done.fulfill()
        }
        await fulfillment(of: [done], timeout: 250)
        try draft.assertOnlyChanged(.reference, to: expected)
        guard case .completed = terminal else {
            XCTFail("Unexpected outcome: \(String(describing: terminal))")
            return
        }
        let journal = try SkydiveJournal(folder: folder)
        let row = try XCTUnwrap(journal.load(id: taskID, owner: "synthetic"))
        XCTAssertEqual(row.verifiedCount, 1)
        XCTAssertFalse(row.pending)
        let target = try SkydiveTarget(window)
        try await target.activate()
        XCTAssertEqual(try target.readFocused(), expected)
        print("Verified synthetic value:", expected)
    }
}
#endif
