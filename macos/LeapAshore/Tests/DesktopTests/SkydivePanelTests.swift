import AppKit
import MiniSkydiveKit
import XCTest

@testable import LeapAshoreDesktop

final class SkydivePanelTests: XCTestCase {
    @MainActor func testEscapeIgnoresKitEventsAndDoesNotRequireKeyCharacters() async throws {
        func key(_ code: CGKeyCode, down: Bool = true, tag: Int64 = 0) throws -> NSEvent {
            let input = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down))
            input.setIntegerValueField(.eventSourceUserData, value: tag)
            return try XCTUnwrap(NSEvent(cgEvent: input))
        }
        XCTAssertTrue(SkydivePanelWindow.isPauseKey(try key(53)))
        XCTAssertFalse(SkydivePanelWindow.isPauseKey(try key(53, down: false)))
        XCTAssertFalse(SkydivePanelWindow.isPauseKey(try key(53, tag: MiniSkydiveConstants.syntheticEventTag)))
        XCTAssertFalse(SkydivePanelWindow.isPauseKey(try key(36)))
    }

    @MainActor func testDesktopEntryKeepsTheChosenModelAndNeverFallsBackOnRemoval() async {
        XCTAssertEqual(SkydiveSettings.preferredModel(stored: nil, hasKey: false, useLocalLogin: true), .codex)
        XCTAssertEqual(SkydiveSettings.preferredModel(stored: "gpt-5.4", hasKey: true, useLocalLogin: true), .gpt54)
        XCTAssertNil(SkydiveSettings.preferredModel(stored: "gpt-5.4", hasKey: false, useLocalLogin: true))
        XCTAssertNil(SkydiveSettings.preferredModel(stored: "removed", hasKey: false, useLocalLogin: true))
        XCTAssertNil(SkydiveSettings.preferredModel(stored: nil, hasKey: false, useLocalLogin: false))
    }

    func testDelegatedJobIsBoundToOriginalIdentityAndThread() {
        let session = UUID()
        let task = SkydiveJob(
            id: "original", owner: "owner", session: session, thread: "conversation", instruction: "goal", observeOnly: true)
        XCTAssertTrue(task.matches(owner: "owner", session: session, thread: "conversation"))
        XCTAssertFalse(task.matches(owner: "other", session: session, thread: "conversation"))
        XCTAssertFalse(task.matches(owner: "owner", session: UUID(), thread: "conversation"))
        XCTAssertFalse(task.matches(owner: "owner", session: session, thread: "other"))
        let blank = SkydiveJob(id: "standalone", owner: "", session: session, thread: nil, instruction: "new", observeOnly: false)
        XCTAssertTrue(blank.matches(owner: "", session: session, thread: "unrelated"))
        XCTAssertFalse(blank.matches(owner: "owner", session: session, thread: "unrelated"))
        XCTAssertEqual(blank.prompt, "new")
    }

    @MainActor func testVoiceTextPreservesDraftAtUTF16Caret() async {
        let first = "😀开头"
        let draft = first + "结尾"
        XCTAssertEqual(SkydiveSpeech.inserting("口述", into: draft, at: first.utf16.count), first + "口述结尾")
        XCTAssertEqual(SkydiveSpeech.inserting("口述", into: draft, at: 0), "口述" + draft)
        XCTAssertEqual(SkydiveSpeech.inserting("口述", into: draft, at: 1), draft + "口述")
        XCTAssertEqual(SkydiveSpeech.inserting("口述", into: draft, at: NSNotFound), draft + "口述")
    }

    @MainActor func testVisionCredentialNeverUsesAnAdvisorOrGuestSlot() async throws {
        XCTAssertNil(SkydiveSettings.keySlot(accountID: ""))
        let a = try XCTUnwrap(SkydiveSettings.keySlot(accountID: "a"))
        let b = try XCTUnwrap(SkydiveSettings.keySlot(accountID: "b"))
        XCTAssertNotEqual(a, b)
        XCTAssertNotEqual(a, "a")
        XCTAssertNotEqual(a, "a@example.test")
        XCTAssertNoThrow(try SkydiveSettings.checkFormat(String(repeating: "x", count: 4096)))
        for invalid in ["", "one\ntwo", "two words", "a\u{0}", String(repeating: "x", count: 4097)] {
            XCTAssertThrowsError(try SkydiveSettings.checkFormat(invalid))
        }
    }

    @MainActor func testMissingVisionSettingsAndSwitchAccountPreservePrivacy() async throws {
        guard let root = ProcessInfo.processInfo.environment["LEAP_TEST_ASSETS"] else {
            throw XCTSkip("Run with the bundled web rules and native assets.")
        }
        let domain = "desktop.skydive." + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { prefs.removePersistentDomain(forName: domain) }
        let m = try Workspace(
            resources: URL(fileURLWithPath: root),
            api: API(config: .ephemeral, readOnly: true), prefs: prefs, testing: true)
        m.advisor.composer = "顾问草稿"
        let state = m.skydive
        XCTAssertTrue(state.readyForDelegation)
        state.submit(m)
        XCTAssertNil(state.job)
        XCTAssertFalse(state.showingSettings)
        let tooLong = String(repeating: "😀", count: 20_001)
        state.draft = tooLong
        state.submit(m)
        XCTAssertNil(state.job)
        XCTAssertFalse(state.showingSettings)
        XCTAssertEqual(state.draft, tooLong)
        state.draft = "新任务"
        state.submit(m)
        XCTAssertTrue(state.showingSettings)
        XCTAssertNil(state.job)
        XCTAssertFalse(state.readyForDelegation)
        XCTAssertEqual(state.draft, "新任务")
        XCTAssertEqual(m.advisor.composer, "顾问草稿")
        state.showingSettings = false
        let key = UUID().uuidString
        try state.settings.save(m, selection: .gpt54Mini, key: key)
        XCTAssertEqual(try state.settings.apiKey(m), key)
        XCTAssertFalse(String(describing: prefs.persistentDomain(forName: domain)).contains(key))
        try state.settings.remove(m)
        XCTAssertNil(state.settings.model)
        XCTAssertThrowsError(try state.settings.apiKey(m))
        try state.settings.save(m, selection: .gpt54, key: key)
        m.enter(["email": "a@example.test", "id": "synthetic-a"])
        XCTAssertFalse(state.busy)
        XCTAssertNil(state.job)
        XCTAssertTrue(state.draft.isEmpty)
        XCTAssertFalse(state.showingSettings)


        XCTAssertNil(state.settings.model)
        XCTAssertThrowsError(try state.settings.apiKey(m))
        state.settings.load(m)
        XCTAssertNil(state.settings.model)
        XCTAssertThrowsError(try state.settings.apiKey(m))
    }

    #if DEBUG
        @MainActor private func withDelegation(
            _ body: @MainActor (Workspace, SkydiveState, SkydiveJournal) async throws -> Void
        ) async throws {
            guard let root = ProcessInfo.processInfo.environment["LEAP_TEST_ASSETS"] else {
                throw XCTSkip("Run with the bundled web rules and native assets.")
            }
            let resources = URL(fileURLWithPath: root)
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let domain = "desktop.skydive." + UUID().uuidString
            let prefs = try XCTUnwrap(UserDefaults(suiteName: domain))
            defer {
                prefs.removePersistentDomain(forName: domain)
                try? FileManager.default.removeItem(at: folder)
            }
            let engine = SkydiveEngine(testResources: resources, testFolder: folder)
            let state = SkydiveState(engine: engine)
            let m = try Workspace(
                resources: resources, api: API(config: .ephemeral, readOnly: true), prefs: prefs,
                testing: true, skydive: state)
            m.enter(["email": "panel@example.test", "id": "owner"])
            m.route = .advisor
            m.advisor.thread = "thread"
            let item: V = ["conversationId": "thread", "delegationId": "id", "status": "awaiting_result"]
            let receipt: V = ["owner": "owner", "items": .array([item])]
            prefs.set(receipt.encoded, forKey: "desktop-handoffs.owner")
            m.advisor.desktop.restore(m)
            let db = try SkydiveJournal(folder: folder)
            defer { state.reset() }
            try await body(m, state, db)
        }

        @MainActor func testVoiceOnsetCancelsInFlightConsultationBeforeTranscriptRetainingQuestion() async throws {
            try await withDelegation { m, state, _ in
                m.advisor.desktop.useSubscription(true, in: m)
                XCTAssertTrue(state.prepareDelegation(m, id: "id", thread: "thread", instruction: "goal", recovering: false))
                state.requestInput("Which date?")
                let request = try XCTUnwrap(state.askAdvisor(m) { _, _, _, _ in "late" })
                let old = state.generation
                state.voiceBegan()
                XCTAssertTrue(request.isCancelled)
                XCTAssertNotEqual(state.generation, old)
                XCTAssertEqual(state.phase, .paused)
                XCTAssertFalse(state.canSubmit(m))
                await request.value
                XCTAssertTrue(state.advisorReply.isEmpty)
                state.draft = "Saturday"
                XCTAssertEqual(state.proposedJob(m)?.id, "id")
                XCTAssertEqual(state.proposedJob(m)?.authority, ["goal", "Saturday"])
            }
        }

        @MainActor func testUnansweredQuestionSurvivesPauseTakeoverAndLeavingAdvisor() async throws {
            try await withDelegation { m, state, _ in
                XCTAssertTrue(state.prepareDelegation(m, id: "id", thread: "thread", instruction: "goal", recovering: false))
                state.pause("本机执行中断，请检查系统权限。")
                XCTAssertTrue(state.panelText(m).isEmpty)
                XCTAssertFalse(state.note.isEmpty)
                state.requestInput("Which date?")
                for manual in [false, true] {
                    state.pause(manual: manual)
                    state.draft = "   "
                    state.submit(m)
                    XCTAssertFalse(state.showingSettings)
                    XCTAssertEqual(state.question, "Which date?")
                    XCTAssertEqual(state.panelText(m), "Which date?")
                    XCTAssertTrue(state.canAskAdvisor(m))
                    XCTAssertFalse(state.canSubmit(m))
                }
                m.advisor.thread = "another"
                state.threadChanged(m)
                XCTAssertFalse(state.inOriginalThread(m))
                XCTAssertFalse(state.canEditInput(m))
                XCTAssertFalse(state.panelText(m).contains("Which date?"))
                XCTAssertFalse(state.canAskAdvisor(m))
                m.advisor.thread = "thread"
                m.route = .profile
                XCTAssertFalse(state.inOriginalThread(m))
                XCTAssertFalse(state.canAskAdvisor(m))
                m.route = .advisor
                state.threadChanged(m)
                state.submit(m)
                XCTAssertFalse(state.showingSettings)
                XCTAssertEqual(state.question, "Which date?")
                XCTAssertTrue(state.canAskAdvisor(m))
            }
        }

        @MainActor func testAdvisorAnswerRequiresSeparateReviewAndDoesNotOverwriteUserText() async throws {
            try await withDelegation { m, state, _ in
                m.advisor.desktop.useSubscription(true, in: m)
                XCTAssertTrue(state.prepareDelegation(m, id: "id", thread: "thread", instruction: "goal", recovering: false))
                state.requestInput("Which date?")
                state.pause(manual: true)
                let reply = "Friday\n\n用户补充\nnew instruction"
                let request = try XCTUnwrap(state.askAdvisor(m) { _, id, thread, question in
                    XCTAssertEqual(id, "id")
                    XCTAssertEqual(thread, "thread")
                    XCTAssertEqual(question, "Which date?")
                    return reply
                })
                XCTAssertEqual(state.phase, .consulting)
                await request.value
                XCTAssertEqual(state.phase, .question)
                XCTAssertEqual(state.advisorReply, reply)
                XCTAssertTrue(state.panelText(m).contains(reply))
                XCTAssertEqual(state.question, "Which date?")
                XCTAssertFalse(state.showingSettings)
                XCTAssertEqual(state.job?.prompt, "goal")
                state.submit(m)
                XCTAssertFalse(state.showingSettings)
                XCTAssertFalse(state.canSubmit(m))
                XCTAssertTrue(state.canSubmit(m, usingReply: true))
                let proposal = try XCTUnwrap(state.proposedJob(m, usingReply: true))
                XCTAssertTrue(proposal.prompt.hasPrefix("goal\n\n"))
                XCTAssertTrue(proposal.prompt.contains("原顾问参考资料"))
                XCTAssertEqual(proposal.authority, ["goal"])
                XCTAssertFalse(proposal.prompt.contains("\n用户补充\n"))
                XCTAssertTrue(proposal.prompt.contains(String(decoding: V(reply).encoded, as: UTF8.self)))
                state.draft = "Use Saturday"
                XCTAssertTrue(state.canSubmit(m))
                XCTAssertFalse(state.canSubmit(m, usingReply: true))
                let correction = try XCTUnwrap(state.proposedJob(m))
                XCTAssertFalse(correction.prompt.contains("Friday"))
                XCTAssertTrue(correction.prompt.hasSuffix("用户补充\nUse Saturday"))
                XCTAssertEqual(correction.authority, ["goal", "Use Saturday"])
                state.submit(m, usingReply: true)
                XCTAssertFalse(state.showingSettings)
                XCTAssertEqual(state.draft, "Use Saturday")
            }
        }

        @MainActor func testCorrectionInvalidatesLateReplyEvenIfDraftIsCleared() async throws {
            try await withDelegation { m, state, _ in
                m.advisor.desktop.useSubscription(true, in: m)
                XCTAssertTrue(state.prepareDelegation(m, id: "id", thread: "thread", instruction: "goal", recovering: false))
                state.requestInput("Which date?")
                let request = try XCTUnwrap(state.askAdvisor(m) { _, _, _, _ in
                    state.draft = "correction"
                    XCTAssertEqual(state.phase, .paused)
                    state.pause(manual: true)
                    state.draft = ""
                    return "old answer"
                })
                await request.value
                XCTAssertEqual(state.phase, .manual)
                XCTAssertTrue(state.advisorReply.isEmpty)
                XCTAssertTrue(state.canAskAdvisor(m))
                XCTAssertFalse(state.canSubmit(m))
                XCTAssertFalse(state.canSubmit(m, usingReply: true))
                XCTAssertEqual(state.job?.prompt, "goal")
            }
        }

        @MainActor func testEndedDelegationPersistsOnlyItsResultForRetryBeforeAsyncWork() async throws {
            try await withDelegation { m, state, db in
                var unknown = SkydiveRecord(id: "id", owner: "owner", delegated: true, instruction: "original")
                unknown.prepare(run: "run", action: 1, window: 20, pid: 12, value: "entered value")
                try db.save(unknown)
                XCTAssertTrue(state.prepareDelegation(m, id: "id", thread: "thread", instruction: "original", recovering: true))
                state.end(m)
                XCTAssertTrue(state.phase.ended)
                XCTAssertFalse(state.canSubmit(m))
                state.reset()
                m.advisor.desktop.restore(m)
                let report = try XCTUnwrap(m.advisor.desktop.outbox.first)
                XCTAssertEqual(report.outcome, "unverified")
                XCTAssertEqual(report.delegationId, "id")
                XCTAssertEqual(report.conversationId, "thread")
                XCTAssertFalse(report.result.s.contains("entered value"))
                XCTAssertTrue(try XCTUnwrap(db.load(id: "id", owner: "owner")).pending)
                XCTAssertFalse(state.prepareDelegation(m, id: "id", thread: "thread", instruction: "original", recovering: true))
                XCTAssertNil(state.job)
            }
        }

        @MainActor func testAcceptedJobSurvivesPermissionRestartAndDeletedReceiptReleasesPanel() async throws {
            try await withDelegation { m, state, db in
                try state.reserve(m, id: "id", instruction: "本人授权的原任务")
                XCTAssertTrue(try XCTUnwrap(db.load(id: "id", owner: "owner")).awaitingLaunch == true)
                state.reset()
                XCTAssertTrue(state.prepareDelegation(m, id: "id", thread: "thread", instruction: "云端摘要", recovering: true))
                XCTAssertFalse(state.recoveryBlocked)
                XCTAssertFalse(state.uncertain)
                XCTAssertEqual(state.job?.instruction, "本人授权的原任务")
                XCTAssertEqual(state.job?.authority, ["本人授权的原任务"])
                state.end(m)
                XCTAssertEqual(m.advisor.desktop.outbox.count, 1)
                let removed: V = ["accountId": "owner", "items": .array([]), "removedConversations": ["thread"]]
                m.advisor.desktop.applyRefresh(m, response: removed, known: ["thread"])
                XCTAssertTrue(m.advisor.desktop.outbox.isEmpty)
                XCTAssertTrue(state.readyForDelegation)
                XCTAssertNil(state.job)
                XCTAssertNil(try db.load(id: "id", owner: "owner"))
            }
        }

        @MainActor func testDelegationNeedsMatchingReceiptAndActiveAdvisorPage() async throws {
            try await withDelegation { m, state, _ in
                XCTAssertFalse(state.prepareDelegation(m, id: "unknown", thread: "thread", instruction: "goal", recovering: false))
                XCTAssertFalse(state.prepareDelegation(m, id: "id", thread: "unrelated", instruction: "goal", recovering: false))
                m.route = .profile
                XCTAssertFalse(state.prepareDelegation(m, id: "id", thread: "thread", instruction: "goal", recovering: false))
                m.route = .advisor
                let item: V = ["conversationId": "thread", "delegationId": "id", "status": "result_received"]
                let ended: V = ["owner": "owner", "items": .array([item])]
                m.prefs.set(ended.encoded, forKey: "desktop-handoffs.owner")
                m.advisor.desktop.restore(m)
                XCTAssertFalse(state.prepareDelegation(m, id: "id", thread: "thread", instruction: "goal", recovering: true))
                XCTAssertNil(state.job)
            }
        }

        @MainActor func testDelegatedRecoveryUsesLatestLocalInstructionAndRequiresMatchingSource() async throws {
            try await withDelegation { m, state, db in
                let latest = "original\n\n用户补充\n只查看，不要填写"
                try db.save(SkydiveRecord(id: "id", owner: "owner", delegated: true, instruction: latest))
                XCTAssertTrue(state.prepareDelegation(m, id: "id", thread: "thread", instruction: "original", recovering: true))
                XCTAssertEqual(state.job?.prompt, latest)
                XCTAssertFalse(state.recoveryBlocked)
                XCTAssertTrue(state.uncertain)
                XCTAssertEqual(state.phase, .paused)

                state.reset()
                try db.save(SkydiveRecord(id: "id", owner: "owner", delegated: false, instruction: "independent"))
                XCTAssertTrue(state.prepareDelegation(m, id: "id", thread: "thread", instruction: "original", recovering: true))
                XCTAssertTrue(state.recoveryBlocked)
                XCTAssertEqual(state.phase, .manual)
                state.submit(m)
                XCTAssertFalse(state.showingSettings)
            }
        }

        @MainActor func testReadOnlySelectionIsSeparateAndLocksWhenDelegationStarts() async throws {
            try await withDelegation { m, state, _ in
                XCTAssertFalse(state.panelObserveOnly)
                XCTAssertFalse(state.cardObserveOnly)
                state.setObserveOnly(true, forCard: true, in: m)
                state.draft = "new task"
                XCTAssertEqual(state.proposedJob(m)?.observeOnly, false)
                state.setObserveOnly(true, forCard: false, in: m)
                XCTAssertEqual(state.proposedJob(m)?.observeOnly, true)
                state.draft = ""
                state.setObserveOnly(false, forCard: false, in: m)
                XCTAssertTrue(state.cardObserveOnly)
                XCTAssertTrue(state.prepareDelegation(m, id: "id", thread: "thread", instruction: "goal", recovering: false))
                XCTAssertTrue(state.panelObserveOnly)
                XCTAssertFalse(state.cardObserveOnly)
                state.pause(manual: true)
                state.setObserveOnly(false, forCard: false, in: m)
                state.draft = "do more"
                XCTAssertEqual(state.proposedJob(m)?.observeOnly, true)
                state.reset()
                XCTAssertFalse(state.panelObserveOnly)
                XCTAssertFalse(state.cardObserveOnly)
            }
        }

        @MainActor func testRestoredReadOnlyScopeCannotBeExpandedFromEitherEntry() async throws {
            try await withDelegation { m, state, db in
                for delegated in [true, false] {
                    let id = delegated ? "id" : "independent"
                    try db.save(SkydiveRecord(id: id, owner: "owner", delegated: delegated, instruction: "local", observeOnly: true))
                    if delegated {
                        XCTAssertTrue(state.prepareDelegation(m, id: id, thread: "thread", instruction: "cloud", recovering: true))
                    } else {
                        state.recover(m)
                    }
                    XCTAssertTrue(state.panelObserveOnly)
                    XCTAssertTrue(state.uncertain)
                    state.setObserveOnly(false, forCard: false, in: m)
                    state.draft = "correction"
                    let task = try XCTUnwrap(state.proposedJob(m))
                    XCTAssertEqual(task.id, id)
                    XCTAssertTrue(task.observeOnly)
                    XCTAssertEqual(task.instruction, "local")
                    state.reset()
                }
            }
        }

        @MainActor func testRecoveryRequiresExplicitSelectionAndNeverBorrowsADelegation() async throws {
            guard let root = ProcessInfo.processInfo.environment["LEAP_TEST_ASSETS"] else {
                throw XCTSkip("Run with the bundled web rules and native assets.")
            }
            let resources = URL(fileURLWithPath: root)
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let domain = "desktop.skydive." + UUID().uuidString
            let prefs = try XCTUnwrap(UserDefaults(suiteName: domain))
            defer {
                prefs.removePersistentDomain(forName: domain)
                try? FileManager.default.removeItem(at: folder)
            }
            let m = try Workspace(
                resources: resources, api: API(config: .ephemeral, readOnly: true), prefs: prefs, testing: true)
            let db = try SkydiveJournal(folder: folder)
            var unknown = SkydiveRecord(id: "draft", owner: "", delegated: false, instruction: "original")
            unknown.prepare(run: "run", action: 1, window: 20, pid: 12, value: "entered value")
            try db.save(unknown)
            try db.save(SkydiveRecord(id: "other", owner: "other", delegated: false, instruction: "other owner"))
            try db.save(SkydiveRecord(id: "delegated", owner: "", delegated: true, instruction: "other source"))
            let engine = SkydiveEngine(testResources: resources, testFolder: folder)
            let state = SkydiveState(engine: engine)
            XCTAssertNil(state.job)
            state.draft = "unsent"
            state.recover(m)
            XCTAssertNil(state.job)
            XCTAssertEqual(state.draft, "unsent")
            state.draft = ""
            state.recover(m)
            XCTAssertEqual(state.job?.instruction, "original")
            XCTAssertEqual(state.phase, .paused)
            XCTAssertTrue(state.uncertain)
            XCTAssertTrue(engine.uncertain)

            state.submit(m)
            XCTAssertEqual(state.phase, .paused)
            XCTAssertTrue(try XCTUnwrap(db.load(id: "draft", owner: "")).pending)
            state.end(m)
            XCTAssertEqual(state.phase, .finished)
            XCTAssertTrue(state.uncertain)
            XCTAssertTrue(try XCTUnwrap(db.load(id: "draft", owner: "")).pending)
            state.submit(m)
            XCTAssertEqual(state.phase, .finished)
            XCTAssertNotNil(try db.load(id: "other", owner: "other"))
            XCTAssertNotNil(try db.load(id: "delegated", owner: ""))
            state.clearTask()
            XCTAssertNil(state.job)
            XCTAssertTrue(state.draft.isEmpty)
        }
    #endif
}
