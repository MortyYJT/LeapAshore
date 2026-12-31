import AppKit
import XCTest
@testable import LeapAshoreDesktop

final class SkydiveTests: XCTestCase {
    func testLocalFrameCheckToleratesCaretButRejectsChangedLayout() {
        let still = [UInt8](repeating: 255, count: 192 * 144)
        var now = still
        now[14] = 20
        XCTAssertTrue(SkydiveFrame.matches(still, now))
        for i in 21...58 { now[i] = 20 }
        XCTAssertFalse(SkydiveFrame.matches(still, now))
        XCTAssertFalse(SkydiveFrame.matches(still, []))
    }

    func testConcurrentCopiesCannotExecuteAtTheSameTime() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = try SkydiveJournal(folder: folder)
        let other = try SkydiveJournal(folder: folder)
        try first.acquireControl()
        XCTAssertThrowsError(try other.acquireControl())
        first.releaseControl()
        try other.acquireControl()
        XCTAssertThrowsError(try first.acquireControl())
    }

    @MainActor func testBundledChildAnswersBeforeEOF() async throws {
        guard let assets = ProcessInfo.processInfo.environment["LEAP_TEST_ASSETS"] else {
            throw XCTSkip("Run make mac-test with the bundled interpreter")
        }
        let runtime = URL(fileURLWithPath: assets).appendingPathComponent("SkydiveRuntime")
        let child = try SkydiveProcess()
        defer { child.stop() }
        try child.start(runtime.appendingPathComponent("bin/python3"),
                        arguments: ["-I", "-B", "-u", runtime.appendingPathComponent("bridge.py").path])
        child.deadline(10)
        var wire = SkydiveProtocol(run: "isolated")
        var stream = child.lines.makeAsyncIterator()
        let ready = try await stream.next()
        try wire.handshake(XCTUnwrap(ready))
        try await child.send(["type": "start", "protocol": 1, "run_id": "isolated",
                              "model": "codex", "api_key": "", "goal": "isolated fixture"])
        let request = try await stream.next()
        let event = try XCTUnwrap(request)
        XCTAssertEqual(event.type, "capture")
        XCTAssertEqual(try wire.request(event), 1)
        child.stop()
        XCTAssertFalse(child.running)
    }

    func testProtocolBindsEveryRequestToCurrentRunAndFreshFrame() throws {
        var pipe = SkydiveProtocol(run: "current")
        XCTAssertThrowsError(try pipe.request(["type": "capture", "run_id": "current", "id": 1]))
        XCTAssertThrowsError(try pipe.handshake(["type": "ready", "protocol": 1, "upstream": "unknown"]))
        try pipe.handshake(["type": "ready", "protocol": 1, "upstream": V(SkydiveProtocol.revision)])
        XCTAssertThrowsError(try pipe.request(["type": "capture", "run_id": "stale", "id": 1]))
        let frame: V = ["type": "capture", "run_id": "current", "id": 1]
        XCTAssertEqual(try pipe.request(frame), 1)
        XCTAssertThrowsError(try pipe.request(frame))
        let action: V = [
            "type": "action", "run_id": "current", "id": 2, "frame_id": 1,
            "verb": "click", "args": ["x": 998, "y": 200],
        ]
        XCTAssertThrowsError(try pipe.request(action.with(["frame_id": 0])))
        XCTAssertEqual(try pipe.request(action), 2)
        XCTAssertThrowsError(try pipe.request(action.with(["id": 3])))
        XCTAssertFalse(pipe.canFinish)
        _ = try pipe.request(frame.with(["id": 3]))
        XCTAssertTrue(pipe.canFinish)
    }

    func testOnlyBoundedFieldOperationsAreUnderstood() throws {
        let box = CGRect(x: -400, y: 80, width: 600, height: 400)
        let click: V = ["verb": "click", "args": ["x": 500, "y": 750]]
        XCTAssertEqual(try SkydiveAction(click, in: box), .focus(CGPoint(x: -100, y: 380)))
        for args: V in [["x": 1001, "y": 10], ["x": -1, "y": 1], ["x": "50", "y": 5], ["x": 1]] {
            XCTAssertThrowsError(try SkydiveAction(click.with(["args": args]), in: box))
        }
        for verb in ["press", "key", "double_click", "run", "upload", "submit", "shell"] {
            XCTAssertThrowsError(try SkydiveAction(click.with(["verb": V(verb)]), in: box))
        }
        for value in ["", "x\n", "x\r", "x\t", String(repeating: "中", count: 2001)] {
            XCTAssertThrowsError(try SkydiveAction(["verb": "type", "args": ["text": V(value)]], in: box))
        }
        XCTAssertEqual(try SkydiveAction(["verb": "type", "args": ["text": "中文"]], in: box), .fill("中文"))
    }

    func testNoModelDecisionFromPartialOrToolOutput() throws {
        let partial: V = ["type": "item.completed", "item": ["type": "agent_message", "phase": "commentary", "text": "x"]]
        let final: V = ["type": "item.completed", "item": ["type": "agent_message", "phase": "final_answer", "text": "result"]]
        let end: V = ["type": "turn.completed"]
        XCTAssertEqual(try SkydiveCodex.answer([partial, final, end]), "result")
        XCTAssertThrowsError(try SkydiveCodex.answer([partial, end]))
        XCTAssertThrowsError(try SkydiveCodex.answer([final]))
        XCTAssertThrowsError(try SkydiveCodex.answer([final, ["type": "turn.failed"], end]))
        XCTAssertThrowsError(try SkydiveCodex.answer([["type": "item.started", "item": ["type": "command_execution"]], final, end]))
    }

    func testRecoverySeparatesAccountsAndNewTasksFromUnverifiedWrites() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try SkydiveJournal(folder: root)
        var item = SkydiveRecord(id: "one", owner: "A", delegated: false, instruction: "synthetic")
        let field = Data("first".utf8)
        item.prepare(run: "r", action: 2, window: 40, pid: 20, field: field, value: "draft text")
        try db.save(item)
        let recovered = try SkydiveJournal(folder: root)
        XCTAssertNil(try recovered.latest(owner: "B"))
        XCTAssertNil(try recovered.load(id: "one", owner: "B"))
        var read = try XCTUnwrap(recovered.latest(owner: "A"))
        XCTAssertTrue(read.pending)
        XCTAssertFalse(try read.verify(window: 41, pid: 20, field: field, value: "draft text"))
        XCTAssertFalse(try read.verify(window: 40, pid: 20, field: field, value: "wrong"))
        XCTAssertFalse(try read.verify(window: 40, pid: 20, field: Data("other".utf8), value: "draft text"))
        XCTAssertTrue(read.pending)
        XCTAssertTrue(try read.verify(window: 40, pid: 20, field: field, value: "draft text"))
        try recovered.save(read)
        XCTAssertFalse(try XCTUnwrap(db.load(id: "one", owner: "A")).pending)
        try db.save(SkydiveRecord(id: "two", owner: "A", delegated: true, instruction: "other"))
        XCTAssertEqual(try db.latest(owner: "A")?.id, "one")
        try db.remove(id: "one", owner: "B")
        XCTAssertEqual(try db.latest(owner: "A")?.id, "one")
        try db.remove(id: "one", owner: "A")
        XCTAssertNil(try db.latest(owner: "A"))
    }
}
