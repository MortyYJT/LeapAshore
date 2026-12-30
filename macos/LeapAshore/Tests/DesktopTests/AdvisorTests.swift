import XCTest

@testable import LeapAshoreDesktop

#if DEBUG
    final class AdvisorTests: XCTestCase {
        @MainActor func testAdvisorTransportReplay() async throws {
            let env = ProcessInfo.processInfo.environment
            guard let number = env["LEAP_TEST_PORT"], let port = UInt16(number),
                let root = env["LEAP_TEST_ASSETS"], let mail = env["LEAP_TEST_MAIL"]
            else {
                throw XCTSkip("Tools/check-desktop.py brings up the local SSE fixture.")
            }
            let domain = "desktop.stream." + UUID().uuidString
            let prefs = try XCTUnwrap(UserDefaults(suiteName: domain))
            defer { prefs.removePersistentDomain(forName: domain) }
            let api = API(testPort: port)
            let m = try Workspace(resources: URL(fileURLWithPath: root), api: api, prefs: prefs, testing: true)
            let email = "advisor-transport@example.test"
            try await api.send("auth/code", "POST", ["email": V(email)])
            let inbox = try String(contentsOfFile: mail, encoding: .utf8).split(whereSeparator: \.isWhitespace)
            XCTAssertEqual(String(inbox.dropLast().last ?? ""), email)
            try await m.login(email, try XCTUnwrap(inbox.last).description)
            XCTAssertTrue(m.signedIn)
            let chat = m.advisor
            func say(_ question: String) async throws -> V {
                chat.composer = question
                chat.send(m)
                await chat.task?.value
                XCTAssertFalse(chat.running)
                return try XCTUnwrap(chat.turns.last)
            }
            let normal = try await say("normal")
            XCTAssertEqual(normal.state, "done")
            XCTAssertEqual(normal.blocks[0].status, "done")
            XCTAssertEqual(normal.blocks[1].type, "citations")
            XCTAssertEqual(m.rules("answerText", normal), "申请进度 [1]")
            let thread = chat.thread
            let pending = try await say("propose")
            XCTAssertEqual(pending.state, "waiting")
            let card = try XCTUnwrap(pending.blocks.list.last)
            chat.send(m, answer: (card.with(["id": "wrong"]), true))
            XCTAssertFalse(chat.running)
            XCTAssertEqual(chat.turns.last, pending)
            chat.send(m, answer: (card, false))
            await chat.task?.value
            XCTAssertEqual(chat.turns.last?.blocks[1].state, "declined")
            XCTAssertEqual(chat.turns.last?.state, "done")
            let retry = try await say("propose")
            chat.send(m, answer: (retry.blocks[1], true))
            await chat.task?.value
            XCTAssertEqual(chat.turns.last?.blocks[1].state, "approved")
            XCTAssertEqual(chat.turns.last?.state, "done")
            let dropped = try await say("disconnect")
            XCTAssertEqual(dropped.state, "failed")
            XCTAssertEqual(dropped.blocks[1].code, "network")
            let limited = try await say("limit")
            XCTAssertEqual(limited.state, "failed")
            XCTAssertEqual(limited.blocks[0].message, "本次限流")
            chat.composer = "stop"
            chat.send(m)
            for _ in 0..<100 {
                if chat.turns.last?.blocks[0].type == "text" { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertTrue(chat.running)
            chat.stop(m)
            await chat.task?.value
            await chat.stopRequest?.value
            XCTAssertEqual(chat.turns.last?.state, "stopped")
            XCTAssertEqual(m.rules("answerText", try XCTUnwrap(chat.turns.last)), "部分内容")
            let status = try await say("stopped?")
            XCTAssertEqual(m.rules("answerText", status), "已停止")
            chat.reset()
            chat.restore(m)
            XCTAssertEqual(chat.thread, thread)
            XCTAssertEqual(chat.turns.last, status)
            chat.composer = "私人草稿"
            m.enter(["email": "other@example.test"])
            XCTAssertTrue(chat.turns.isEmpty && chat.composer.isEmpty)
            XCTAssertNotEqual(chat.thread, thread)
            m.enter(["email": V(email)])
            XCTAssertEqual(chat.thread, thread)
            chat.startFresh(m)
            XCTAssertTrue(chat.turns.isEmpty)
            XCTAssertNil(m.rules.issue)
            try await m.signOut()
            print(
                "desktop fixture: replayed SSE chunks + citations + accept/decline + stop + disconnect + limit + history isolation"
            )
        }
    }
#endif
