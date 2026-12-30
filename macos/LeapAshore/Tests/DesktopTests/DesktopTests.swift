import XCTest

@testable import LeapAshoreDesktop

final class DesktopTests: XCTestCase {
    @MainActor func testBundledWebRules() async throws {
        guard let folder = ProcessInfo.processInfo.environment["LEAP_TEST_ASSETS"] else {
            throw XCTSkip("Use make mac-test to build and test the bundled rules")
        }
        let rules = try Rules(URL(fileURLWithPath: folder))
        XCTAssertEqual(try rules.apply("normalizeEmail", ["  LEAP@example.test "]), "leap@example.test")
        XCTAssertTrue(try rules.apply("isSixDigits", ["001234"]).flag)
        XCTAssertFalse(try rules.apply("isSixDigits", ["00123A"]).flag)
        let course: V = ["name": "Design", "university": "Example University"]
        let ref = try rules.apply("toPortfolioProgram", [course])
        XCTAssertEqual(try rules.apply("toProgramLabel", [ref]), "Design")
        XCTAssertEqual(try rules.apply("toProgramLabel", [["nameEn": ""]]), .null)
    }

    func testWireValues() throws {
        let value: V = ["status": "applying", "checked": false, "mark": 0, "empty": .null, "checks": [1, 2]]
        XCTAssertEqual(value, try V.data(value.encoded))
        XCTAssertTrue(value.mark.present)
        XCTAssertFalse(value["nonexistent"].present)
        XCTAssertEqual(value.checks.list.count, 2)
    }
}

extension DesktopTests {
    func testReadOnlyGuardBeforeIO() async throws {
        let api = API(config: .ephemeral, readOnly: true)
        do {
            _ = try await api.send("auth/code", "POST")
            XCTFail("unexpected write")
        } catch let e as Problem { XCTAssertEqual(e.status, 0) }
        for k in ["../", "profile/..", "./programs", "https://example.test", "//host"] {
            do {
                _ = try await api.get(k)
                XCTFail("unexpected path")
            } catch let p as Problem { XCTAssertEqual(p.status, 0) }
        }
    }

    @MainActor func testPublicCatalogueAndAdvisorStatus() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let root = env["LEAP_TEST_ASSETS"], env["LEAP_READ_PUBLIC"] == "1" else {
            throw XCTSkip("Explicit anonymous network smoke test only")
        }
        let api = API(config: .ephemeral, readOnly: true)
        let domain = "desktop.public." + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { prefs.removePersistentDomain(forName: domain) }
        let m = try Workspace(resources: URL(fileURLWithPath: root), api: api, prefs: prefs, testing: true)
        let visitor = try await api.get("auth/me")
        XCTAssertTrue(visitor.authEnabled.flag && !visitor.account.present)
        await m.refresh()
        XCTAssertFalse(m.signedIn)
        XCTAssertFalse(m.offline)
        XCTAssertEqual(m.schools.list.count, 287)
        XCTAssertEqual(m.schedule.drawing.stretches.list.count, 6)
        XCTAssertFalse(m.materials.lines.list.isEmpty)
        let (courses, count) = try await api.page(
            "programs", ["limit": "10", "q": "Data Science", "offset": "0"])
        XCTAssertTrue(count >= courses.list.count && !courses.list.isEmpty)
        let views = try m.rules.apply("programViews", [courses])
        let hits = try m.rules.apply("hits", [courses, "Data Science", [:], m.universities])
        XCTAssertFalse(hits.list.isEmpty)
        let program = try await api.get("programs", ["ids": views[0].slug.s, "limit": "1"])
        XCTAssertEqual(program[0].slug, views[0].slug)
        let university = try XCTUnwrap(m.schools.list.first { $0.ids.list.contains(views[0].universityId) })
        let (results, limited) = try await api.programList([
            "provider": university.ids.list.map(\.s).joined(separator: ",")
        ])
        XCTAssertFalse(limited)
        XCTAssertTrue(results.list.contains { $0.slug == program[0].slug })
        let status = try await api.get("advisor/status")
        XCTAssertTrue(status.configured.present)
        XCTAssertNil(m.rules.issue)
        print(
            "anonymous GET only: schools=\(m.schools.list.count), programs in search=\(count), school programs=\(results.list.count), advisor configured=\(status.configured.flag)"
        )
    }
}
