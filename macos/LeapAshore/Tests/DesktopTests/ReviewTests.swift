import XCTest

@testable import LeapAshoreDesktop

#if DEBUG
    final class ReviewTests: XCTestCase {
        @MainActor func testSyntheticReviewAndRevoke() async throws {
            let env = ProcessInfo.processInfo.environment
            guard let number = env["LEAP_TEST_PORT"], let port = UInt16(number),
                let root = env["LEAP_TEST_ASSETS"], let mail = env["LEAP_TEST_MAIL"]
            else {
                throw XCTSkip("Use the synthetic reviewer created by Tools/check-desktop.py.")
            }
            let domain = "desktop.reviewer." + UUID().uuidString
            let prefs = try XCTUnwrap(UserDefaults(suiteName: domain))
            defer { prefs.removePersistentDomain(forName: domain) }
            let api = API(testPort: port)
            let m = try Workspace(resources: URL(fileURLWithPath: root), api: api, prefs: prefs, testing: true)
            let email = "reviewer@example.test"
            try await api.send("auth/code", "POST", ["email": V(email)])
            let fakeMail = try String(contentsOfFile: mail, encoding: .utf8).split(
                whereSeparator: \.isWhitespace)
            XCTAssertEqual(String(fakeMail.dropLast().last ?? ""), email)
            try await m.login(email, try XCTUnwrap(fakeMail.last).description)
            XCTAssertTrue(m.admin)
            let status = try await api.get("admin/status")
            XCTAssertGreaterThanOrEqual(status.accounts.total.n, 1)
            XCTAssertTrue(m.rules("outcomeRows", status.advisor.byOutcome7d).isList)
            let list = try await api.get("admin/verification", ["status": "unverified", "q": "QA mathematics"])
            let row = try XCTUnwrap(list.items.list.first)
            XCTAssertTrue(row.snapshotReady.flag)
            let path = "admin/verification/" + row.sourceId.s
            let detail = try await api.get(path)
            XCTAssertTrue(m.rules("confirmGate", detail).enabled.flag)
            let quote = detail.programs[0].fields.list.flatMap { $0.quotes.list }.map { $0["text"] }
            XCTAssertFalse(quote.isEmpty)
            let highlights = m.rules("highlightQuotes", detail.pages[0]["text"], .array(quote))
            XCTAssertTrue(highlights.segments.list.contains { $0.mark.flag })
            let verified = try await api.send(
                path + "/verify", "POST",
                ["contentSha256": detail.version.contentSha256, "digest": detail.digest])
            XCTAssertTrue(verified.source.verifiedAt.present)
            let revoked = try await api.send(path + "/revoke")
            XCTAssertFalse(revoked.source.verifiedAt.present)
            XCTAssertEqual(revoked.history.list.count, 2)
            let gaps = try await api.get("admin/knowledge-gaps")
            let gap = try XCTUnwrap(gaps.gaps.list.first)
            let item = try await api.get("admin/knowledge-gaps/" + gap.id.s)
            XCTAssertFalse(item.questions.list.isEmpty)
            let closed = try await api.send(
                "admin/knowledge-gaps/" + gap.id.s + "/review", "POST", ["decision": "dismiss", "note": "隔离测试"])
            XCTAssertEqual(closed.status, "dismissed")
            XCTAssertNil(m.rules.issue)
            try await m.signOut()
            XCTAssertFalse(m.admin)
            print("desktop fixture: review queue + citation highlighting + verify/revoke + gap review")
        }
    }
#endif
