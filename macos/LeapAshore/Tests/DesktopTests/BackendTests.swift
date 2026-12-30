import XCTest

@testable import LeapAshoreDesktop

#if DEBUG
    final class BackendTests: XCTestCase {
        @MainActor func testIsolatedApplicantLifecycle() async throws {
            let env = ProcessInfo.processInfo.environment
            guard let number = env["LEAP_TEST_PORT"], let port = UInt16(number),
                let root = env["LEAP_TEST_ASSETS"], let mail = env["LEAP_TEST_MAIL"]
            else {
                throw XCTSkip("Use Tools/check-desktop.py to create the scratch service.")
            }
            let directory = URL(fileURLWithPath: root)
            let domain = "desktop.fixture." + UUID().uuidString
            let prefs = try XCTUnwrap(UserDefaults(suiteName: domain))
            defer { prefs.removePersistentDomain(forName: domain) }
            let api = API(testPort: port)
            let m = try Workspace(resources: directory, api: api, prefs: prefs, testing: true)
            let me = try await api.get("auth/me")
            XCTAssertTrue(me.authEnabled.flag)
            XCTAssertFalse(me.account.present)
            let email = "native-applicant@example.test"
            let sent = try await api.send("auth/code", "POST", ["email": V(email)])
            XCTAssertTrue(sent.sent.flag)
            let fakeMail = try String(contentsOfFile: mail, encoding: .utf8).split(
                whereSeparator: \.isWhitespace)
            XCTAssertEqual(String(fakeMail.dropLast().last ?? ""), email)
            let code = try XCTUnwrap(fakeMail.last).description
            XCTAssertEqual(code.count, 6)
            try await m.login(email, code)
            XCTAssertTrue(m.signedIn)
            XCTAssertFalse(m.admin)
            XCTAssertTrue(m.partial.isEmpty, m.partial.keys.joined(separator: ","))
            XCTAssertTrue(m.profile.version.present)
            XCTAssertTrue(m.rows.list.isEmpty)
            print("desktop fixture: real login + cookies + five account reads")
            let p: V = [
                "educationLevel": "本科", "schoolOrigin": "国内", "schoolName": "北京大学", "domesticTier": "985",
                "gpaScale": 100, "gpaScore": 85, "major": "计算机科学", "englishScore": "IELTS 7.0",
                "targetField": "计算机与数据",
                "targetDegree": "授课型硕士", "annualBudgetCny": 400000, "intake": "2027 S2",
            ]
            try await m.saveProfile(p, version: m.profile.version)
            XCTAssertTrue(m.backgroundReady)
            XCTAssertEqual(m.profile.schoolName, p.schoolName)
            XCTAssertEqual(m.profile.gpaScale, 100)
            XCTAssertNil(m.rules.issue)
            let fresh = try await api.get("profile")
            XCTAssertEqual(fresh.version, m.profile.version)
            let reminder = try await api.get("reminders/settings")
            let leads: V = [28, 11, 6, 1]
            let next = try await api.send(
                "reminders/settings", "PUT", ["baseVersion": reminder.version, "leadDays": leads])
            XCTAssertEqual(next.leadDays, leads)
            let manual: V = [
                "school": "测试院校", "name": "测试课程", "round": "第一轮", "status": "applying",
                "deadline": "2027-07-01", "sourceUrl": "https://example.org/deadline", "confirmDeadline": true,
                "materialNotes": "synthetic data",
                "customMaterials": [["id": "c-0000000001ff", "label": "测试材料", "done": false]],
            ]
            let key = UUID().uuidString
            let record = try await m.edit(.null, fields: manual, key: key)
            let again = try await m.edit(.null, fields: manual, key: key)
            XCTAssertEqual(again.id, record.id)
            XCTAssertFalse(m.rules("differsFromForm", record, manual).flag)
            XCTAssertEqual(m.rows.list.count, 1)
            XCTAssertTrue(record.checkedAt.present)
            let modified = try await m.edit(
                record, fields: ["customMaterials": [["id": "c-0000000001ff", "label": "测试材料", "done": true]]])
            XCTAssertEqual(modified.materialsDone, 1)
            // A second writer advances the version before the first editor saves.
            try await api.send(
                "application-records/" + record.id.s, "PATCH",
                ["baseVersion": modified.version, "round": "第二轮"])
            do {
                _ = try await m.edit(modified, fields: ["status": "submitted"])
                XCTFail("The server must reject a stale update")
            } catch let err as Problem { XCTAssertEqual(err.status, 409) }
            XCTAssertEqual(m.item(record.id.s).round, "第二轮")
            let oldStatus = m.item(record.id.s)
            try await api.send(
                "application-records/" + record.id.s, "PATCH",
                ["baseVersion": oldStatus.version, "status": "considering"])
            await m.patchStatus(oldStatus, to: "submitted")
            XCTAssertEqual(m.modal, .statusChange(record.id.s, "submitted"))
            XCTAssertEqual(m.item(record.id.s).status, "considering")
            m.modal = nil
            let before = m.item(record.id.s)
            try await api.send(
                "application-records/" + record.id.s, "PATCH", ["baseVersion": before.version, "round": "第三轮"])
            await m.patchStatus(before, to: "submitted")
            XCTAssertEqual(m.item(record.id.s).round, "第三轮")
            XCTAssertEqual(
                m.rules("changedFields", ["school": "测试院校", "status": "submitted"], before),
                ["status": "submitted"])
            XCTAssertEqual(m.item(record.id.s).status, "submitted")
            try await m.remove(m.item(record.id.s))
            XCTAssertTrue(m.rows.list.isEmpty)
            print("desktop fixture: profile + reminders + create/retry/update/conflict/delete")
            let (raw, capped) = try await api.programList(["field": "计算机与数据", "has_requirements": "true"])
            XCTAssertFalse(capped)
            XCTAssertGreaterThan(raw.list.count, 1)
            let courses = try m.rules.apply("programViews", [raw])
            let result = try m.rules.apply("evaluatePrograms", [m.profile, raw])
            XCTAssertTrue(result.tiers.present)
            try await m.addProgram(courses[0])
            let added = try XCTUnwrap(m.addition)
            XCTAssertTrue(added.confirmed && added.created)
            try await m.undoAddition(added)
            XCTAssertTrue(m.rows.list.isEmpty)
            XCTAssertTrue(m.saved.list.isEmpty)
            try await m.addProgram(courses[0])
            let edited = try XCTUnwrap(m.addition)
            let recordID = edited.record.id
            try await api.send(
                "application-records/" + recordID.s, "PATCH",
                ["baseVersion": edited.record.version, "round": "新一轮"])
            do {
                try await m.undoAddition(edited)
                XCTFail("Undo must not erase a newer edit")
            } catch let issue as Problem { XCTAssertEqual(issue.status, 409) }
            XCTAssertEqual(m.item(recordID.s).round, "新一轮")
            // Stale local list simulates a different device adding the same catalog program first.
            m.rows = []
            try await m.addProgram(courses[0])
            let repeated = try XCTUnwrap(m.addition)
            XCTAssertFalse(repeated.created)
            try await m.undoAddition(repeated)
            XCTAssertEqual(m.rows.list.count, 1)
            XCTAssertEqual(m.rows[0].round, "新一轮")
            XCTAssertEqual(m.rows[0].programId, courses[0].slug)
            let material = try XCTUnwrap(m.rows[0].materials.list.first)
            XCTAssertEqual(material.key, "cv")
            await m.toggleChecks(m.rows[0], items: [material], ready: true)
            XCTAssertNil(m.errorMessage)
            XCTAssertTrue(m.rows[0].materials[0].ready.flag)
            XCTAssertTrue(m.rows[0].materialsReady.flag)
            await m.toggleChecks(m.rows[0], items: m.rows[0].materials.list, ready: false)
            XCTAssertNil(m.errorMessage)
            XCTAssertFalse(m.rows[0].materials[0].ready.flag)
            print(
                "desktop fixture: undo + stale version protection + pre-existing record protection + material check/uncheck"
            )
            XCTAssertEqual(m.savedPortfolio[0].programSlug, courses[0].slug)
            m.choose(courses[1], band: "稳", manual: true)
            m.changeChoices(m.rules("setPrimary", m.choices, courses[1].slug))
            XCTAssertTrue(m.dirty)
            try await m.saveChoices()
            XCTAssertFalse(m.dirty)
            XCTAssertEqual(m.saved.list.count, 2)
            XCTAssertTrue(m.saved.list.contains { $0.programId == courses[1].slug && $0.isPrimary.flag })
            XCTAssertEqual(m.rows.list.count, 2)
            print("desktop fixture: catalogue + tiers + portfolio + primary")
            XCTAssertTrue(m.schedule.sync.present, "schedule sync missing")
            await m.prepareTasks()
            XCTAssertNil(m.partial["taskSync"])
            XCTAssertFalse(m.schedule.sync.present, "a sync cannot feed itself")
            let jobs = m.schedule.drawing.stretches.list.flatMap { $0.jobs.list }
            let step = try XCTUnwrap(jobs.first { $0.row.id.present && $0.producesFile.flag })
            await m.toggleJob(step)
            XCTAssertNil(m.errorMessage)
            let stored = try await api.get("roadmap")
            XCTAssertTrue(stored.tasks.list.contains { $0.id == step.row.id && $0.status == "completed" })
            print("desktop fixture: roadmap generation + task status")
            let bytes = Data("%PDF-1.4\ntest data\n%%EOF".utf8)
            let input = Part(bytes: bytes, mime: "application/pdf", filename: "test.pdf")
            try await m.updateFile { try await api.upload(input, title: "临时材料", task: step.row.id.s) }
            let doc = m.files[0]
            XCTAssertEqual(doc.taskId, step.row.id)
            XCTAssertEqual(doc.currentVersion.versionNo, 1)
            try await m.updateFile { try await api.upload(input, version: doc.id.s) }
            XCTAssertEqual(m.files[0].currentVersion.versionNo, 2)
            let original = try await api.download(doc.id.s, version: 1)
            XCTAssertEqual(original, bytes)
            try await m.updateFile {
                try await api.send("documents/" + doc.id.s + "/archive", "POST", ["kind": "cv"])
            }
            XCTAssertEqual(m.files[0].status, "archived")
            try await m.updateFile { try await api.send("documents/" + doc.id.s + "/submit") }
            XCTAssertEqual(m.files[0].status, "under_review")
            let detail = try await api.get("documents/" + doc.id.s)
            XCTAssertEqual(m.rules("toMaterial", detail).versions.list.count, 2)
            print("desktop fixture: upload + revision + download + classify + submit")
            XCTAssertNil(m.rules.issue)
            try await m.signOut()
            XCTAssertFalse(m.signedIn)
            XCTAssertFalse(m.draft.present)
            XCTAssertTrue(m.files.list.isEmpty)
            let ended = try await api.get("auth/me")
            XCTAssertFalse(ended.account.present)
        }
    }
#endif
