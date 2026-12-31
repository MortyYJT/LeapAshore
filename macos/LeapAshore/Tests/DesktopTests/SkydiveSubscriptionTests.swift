import ApplicationServices
import XCTest
@testable import LeapAshoreDesktop

final class SkydiveSubscriptionTests: XCTestCase {
    func testSupersededFramesCannotSupplyTheNextAction() throws {
        var turn = SkydivePrediction(thread: "active", request: 4)
        XCTAssertNil(try turn.receive(["id": 4, "result": ["turn": ["id": "new"]]]))
        let params: V = ["threadId": "active", "turnId": "new",
                         "item": ["type": "agentMessage", "phase": "final_answer", "text": "current"]]
        let done: V = ["method": "turn/completed",
                       "params": ["threadId": "active", "turn": ["id": "new", "status": "completed"]]]
        for stale: V in [params.with(["threadId": "other"]), params.with(["turnId": "old"])] {
            XCTAssertNil(try turn.receive(["method": "item/completed", "params": stale]))
        }
        var noReply = turn
        XCTAssertThrowsError(try noReply.receive(done))
        XCTAssertNil(try turn.receive(["method": "item/completed", "params": params]))
        XCTAssertEqual(try turn.receive(done), "current")
    }

    func testInterruptedOrToolTurnIsNeverAnAction() throws {
        var turn = SkydivePrediction(thread: "active", request: 7)
        XCTAssertNil(try turn.receive(["id": 7, "result": ["turn": ["id": "first"]]]))
        let item: V = ["threadId": "active", "turnId": "first", "item": ["type": "commandExecution"]]
        XCTAssertThrowsError(try turn.receive(["method": "item/completed", "params": item]))
        XCTAssertThrowsError(try turn.receive(["method": "turn/completed", "params":
            ["threadId": "active", "turn": ["id": "first", "status": "interrupted"]]]))
    }

    func testKeyboardTargetMustSurviveWhileTheModelIsThinking() {
        let frame = CGRect(x: 0, y: 0, width: 1200, height: 700)
        let a = SkydiveSurface(id: 11, pid: 10, rect: frame, titleHash: 9)
        let b = SkydiveSurface(id: 11, pid: 10, rect: frame, titleHash: 12)
        let original = SkydiveKeyboardTarget(owner: 10, window: a, focus: AXUIElementCreateApplication(10))
        XCTAssertTrue(original.matches(original))
        XCTAssertFalse(original.matches(.init(owner: 10, window: b, focus: original.focus)))
        XCTAssertFalse(original.matches(.init(owner: 10, window: a, focus: AXUIElementCreateApplication(11))))
        XCTAssertFalse(original.matches(.init(owner: 11, window: a, focus: original.focus)))
    }

    func testInterruptedEditStaysPendingUntilObservation() throws {
        var record = SkydiveRecord(id: "desk", owner: "", delegated: false, instruction: "edit")
        record.authorizedInstructions = ["edit"]
        try record.prepareGUI(run: "run", action: 1)
        var saved = try JSONDecoder().decode(SkydiveRecord.self, from: JSONEncoder().encode(record))
        XCTAssertTrue(saved.pending)
        XCTAssertThrowsError(try saved.prepareGUI(run: "again", action: 1))
        saved.observedGUI()
        XCTAssertFalse(saved.pending)
        XCTAssertEqual(saved.verifiedCount, 0)
    }

    func testOnlyExplicitIndependentTasksReachGUI() throws {
        let bounds = CGRect(x: 0, y: 0, width: 1200, height: 700)
        let event: V = ["verb": "gui", "args": ["line": "press cmd+l", "effect": "selection"]]
        XCTAssertThrowsError(try SkydiveAction(event, in: bounds))
        XCTAssertEqual(try SkydiveAction(event, in: bounds, desktop: true), .gui("press cmd+l", .selection))
        for effect in ["submit", "pay", "sign", "unknown", "pointer"] {
            XCTAssertThrowsError(try SkydiveAction(event.with(["args": event.args.with(["effect": V(effect)])]),
                                                     in: bounds, desktop: true))
        }
    }
}
