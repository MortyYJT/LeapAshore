import AppKit
import XCTest
@testable import LeapAshoreDesktop

final class SkydiveTests: XCTestCase {
    func testUnacknowledgedWriteCannotBeReplacedOrLostOnResume() throws {
        var row = SkydiveRecord(id: "a", owner: "account", delegated: true, instruction: "draft")
        XCTAssertNil(SkydivePendingWrite(row))
        row.prepare(run: "first", action: 4, window: 10, pid: 20, field: Data([1]), value: "first")
        let pending = try XCTUnwrap(SkydivePendingWrite(row))
        XCTAssertNoThrow(try pending.requireRecord(row, task: "a", owner: "account"))
        XCTAssertThrowsError(try pending.requireRecord(nil, task: "a", owner: "account"))
        XCTAssertNoThrow(try pending.requireRecord(nil, task: "other", owner: "account"))
        XCTAssertNoThrow(try pending.requireRecord(nil, task: "a", owner: "other"))
        row.prepare(run: "other", action: 4, window: 10, pid: 20, field: Data([1]), value: "first")
        XCTAssertThrowsError(try pending.requireRecord(row, task: "a", owner: "account"))
    }
    func testLocalFrameCheckToleratesCaretButRejectsChangedLayout() {
        let still = [UInt8](repeating: 255, count: 192 * 144)
        var now = still
        now[14] = 20
        XCTAssertTrue(SkydiveFrame.matches(still, now))
        for i in 21...58 { now[i] = 20 }
        XCTAssertFalse(SkydiveFrame.matches(still, now))
        XCTAssertFalse(SkydiveFrame.matches(still, []))
    }

    func testMultiDisplayActionUsesGlobalCoordinatesAndIgnoresAnotherAppsClock() throws {
        let bounds = CGRect(x: -1200, y: -300, width: 3000, height: 1500)
        let click: V = ["verb": "click", "args": ["x": 200, "y": 500]]
        let point = CGPoint(x: -600, y: 450)
        XCTAssertEqual(try SkydiveAction(click, in: bounds), .focus(point))
        XCTAssertEqual(try SkydiveAction(["verb": "scroll", "args": ["x": 200, "y": 500, "dy": 50]], in: bounds),
                       .scroll(50, point))
        func frame(_ layout: [UInt8]) -> SkydiveFrame {
            SkydiveFrame(jpeg: Data(), width: 1500, height: 750, bounds: bounds, at: .now, layout: layout)
        }
        var pixels = [UInt8](repeating: 0, count: 192 * 144)
        let first = frame(pixels)
        for i in 10...65 { pixels[i] = 255 }
        XCTAssertTrue(first.matchesDesktop(frame(pixels), around: point))
        for i in 30...45 { pixels[72 * 192 + i] = 255 }
        XCTAssertFalse(first.matchesDesktop(frame(pixels), around: point))
    }

    func testIdenticalButtonsOnAnotherWindowCannotReceiveAnEarlierAction() {
        let box = CGRect(x: -10, y: 0, width: 100, height: 80)
        let a = SkydiveSurface(id: 8, pid: 27, rect: box, titleHash: 55)
        let b = SkydiveSurface(id: 9, pid: 27, rect: box, titleHash: 55)
        var original = SkydiveFrame(jpeg: Data(), width: 100, height: 80, bounds: box, at: .now,
                                    layout: [UInt8](repeating: 123, count: 192 * 144))
        original.surfaces = [a, b]
        let point = CGPoint(x: 50, y: 30)
        var next = original
        XCTAssertTrue(original.matchesDesktop(next, around: point))
        next.surfaces = [b, a]
        XCTAssertFalse(original.matchesDesktop(next, around: point))
        next.priorSurfaces = [a, b]
        XCTAssertNil(next.surface(at: point))
    }

    func testBriefReceiptOmitsIdentifiersAndLinks() {
        XCTAssertEqual(SkydiveFinding.summary("材料仍待本人上传。"), "材料仍待本人上传。")
        for value in ["值为 Q3", "https://example.test", "姓名\n隐私", String(repeating: "甲", count: 61)] {
            XCTAssertEqual(SkydiveFinding.summary(value), "")
        }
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

    func testBrowserOpensWithoutAnArbitraryURLAndMoveIsDisplayRelative() throws {
        let area = CGRect(x: -800, y: 50, width: 1600, height: 1000)
        let open: V = ["verb": "open_browser", "args": [:]]
        XCTAssertEqual(try SkydiveAction(open, in: area), .openBrowser)
        for args: V in [.null, [], ["url": "about:blank"], ["text": "new"]] {
            XCTAssertThrowsError(try SkydiveAction(open.with(["args": args]), in: area))
        }
        let move: V = ["verb": "move_pointer", "args": ["x": 500, "y": 400]]
        XCTAssertEqual(try SkydiveAction(move, in: area), .movePointer(CGPoint(x: 0, y: 450)))
        for args: V in [["x": 1010, "y": 20], ["x": .number(0.2), "y": 4], ["x": 5, "y": 6, "click": true]] {
            XCTAssertThrowsError(try SkydiveAction(move.with(["args": args]), in: area))
        }
    }

    func testBrowserRequestCannotOpenAnotherTabAfterInterruption() throws {
        var row = SkydiveRecord(id: "task", owner: "a", delegated: false, instruction: "打开浏览器")
        XCTAssertThrowsError(try row.prepareBrowser(run: "first", action: 1))
        row.authorizedInstructions = [row.instruction]
        try row.prepareBrowser(run: "first", action: 1)
        let copy = try JSONDecoder().decode(SkydiveRecord.self, from: JSONEncoder().encode(row))
        XCTAssertTrue(copy.pending)
        XCTAssertEqual(copy.browserLaunch, .requested)
        var visible = copy
        try visible.verifyBrowser(observedOnly: true)
        XCTAssertEqual(visible.browserLaunch, .observed)
        XCTAssertThrowsError(try visible.prepareBrowser(run: "next", action: 1))
        var recovered = copy
        XCTAssertThrowsError(try recovered.prepareBrowser(run: "second", action: 1))
        try recovered.verifyBrowser()
        XCTAssertFalse(recovered.pending)
        XCTAssertEqual(recovered.browserLaunch, .opened)
        XCTAssertEqual(recovered.verifiedCount, 0)
        XCTAssertThrowsError(try recovered.prepareBrowser(run: "third", action: 1))
        XCTAssertThrowsError(try recovered.verifyBrowser())
    }

    func testDraftSaveNeedsAnAuthorizedInstructionAndSurvivesInterruption() throws {
        let args: V = ["x": 450, "y": 180, "label": "Save for later", "authorization": "保留草稿"]
        let action: V = ["verb": "save_draft", "args": args]
        let box = CGRect(x: 0, y: 0, width: 1000, height: 1000)
        XCTAssertEqual(try SkydiveAction(action, in: box),
                       .saveDraft(CGPoint(x: 450, y: 180), label: "Save for later", authorization: "保留草稿"))
        for key in ["label", "authorization"] {
            XCTAssertThrowsError(try SkydiveAction(action.with(["args": args.with([key: ""])]), in: box))
        }
        var row = SkydiveRecord(id: "task", owner: "a", delegated: true, instruction: "顾问参考资料：保留草稿")
        row.authorizedInstructions = ["核对这份材料"]
        XCTAssertThrowsError(try row.prepareSave(run: "one", action: 1, window: 22, pid: 8, authorization: "保留草稿"))
        row.authorizedInstructions?.append("请保留草稿，不要提交。")
        try row.prepareSave(run: "one", action: 2, window: 22, pid: 8, authorization: "保留草稿")
        let data = try JSONEncoder().encode(row)
        var restored = try JSONDecoder().decode(SkydiveRecord.self, from: data)
        XCTAssertEqual(restored.draftSave, .requested)
        XCTAssertTrue(restored.pending)
        XCTAssertThrowsError(try restored.prepareSave(run: "two", action: 1, window: 22, pid: 8, authorization: "保留草稿"))
        try restored.verifySave()
        XCTAssertFalse(restored.pending)
        XCTAssertEqual(restored.draftSave, .verified)
        XCTAssertThrowsError(try restored.prepareSave(run: "three", action: 1, window: 22, pid: 8, authorization: "保留草稿"))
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
