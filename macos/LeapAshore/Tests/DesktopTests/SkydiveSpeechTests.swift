import XCTest
@testable import LeapAshoreDesktop

final class SkydiveSpeechTests: XCTestCase {
    func testVoiceOnsetInterruptsOnceBeforeWordsAndIgnoresSeparatedClicks() {
        var turn = SkydiveUtterance()
        for tick in 0...3 {
            XCTAssertFalse(turn.meter(rms: 0.08, duration: 0.04, at: Double(tick)))
            XCTAssertFalse(turn.meter(rms: 0, duration: 0.2, at: Double(tick) + 0.2))
        }
        for tick in 1...3 {
            XCTAssertFalse(turn.meter(rms: 0.03, duration: 0.04, at: 4 + Double(tick) * 0.04))
        }
        XCTAssertTrue(turn.meter(rms: 0.03, duration: 0.04, at: 4.16))
        XCTAssertTrue(turn.preview.isEmpty)
        XCTAssertFalse(turn.meter(rms: 0.03, duration: 0.06, at: 4.22))
        XCTAssertEqual(turn.transcript("改成只看", at: 4.4), .wait)
        XCTAssertEqual(silence(&turn, after: 4.4), .send("改成只看"))
    }

    func testRoomNoiseAfterSendingDoesNotInterruptTheNewTask() {
        var turn = spoken()
        for t in 1...65 { turn.meter(rms: 0.003, duration: 0.04, at: 0.6 + Double(t) * 0.04) }
        XCTAssertEqual(turn.tick(at: 3.2), .send("查看这一页"))
        turn = turn.nextSegment()
        for t in 1...10 { XCTAssertFalse(turn.meter(rms: 0.003, duration: 0.04, at: Double(t) * 0.04)) }
        for t in 1...3 { XCTAssertFalse(turn.meter(rms: 0.03, duration: 0.04, at: 0.4 + Double(t) * 0.04)) }
        XCTAssertTrue(turn.meter(rms: 0.03, duration: 0.04, at: 0.56))
    }

    func testSpeechResumingWhileWaitingForTextPreventsPrematureSubmission() {
        var turn = spoken("")
        XCTAssertEqual(silence(&turn), .finish)
        XCTAssertFalse(turn.meter(rms: 0.03, duration: 0.06, at: 1.46))
        XCTAssertEqual(turn.transcript("只看", at: 1.47), .wait)
        XCTAssertEqual(turn.transcript("只看，不要填写", at: 1.52), .wait)
        XCTAssertEqual(silence(&turn, after: 1.52), .send("只看，不要填写"))
    }

    private func spoken(_ partial: String = "查看这一页") -> SkydiveUtterance {
        var turn = SkydiveUtterance()
        for tick in 1...6 {
            turn.meter(rms: 0.04, duration: 0.1, at: Double(tick) / 10)
        }
        XCTAssertEqual(turn.transcript(partial, at: 0.6), .wait)
        return turn
    }

    private func silence(_ turn: inout SkydiveUtterance, frames: Int = 16, after start: TimeInterval = 0.6)
        -> SkydiveUtterance.Step
    {
        for frame in 1...frames {
            let time = start + Double(frame) * 0.05
            turn.meter(rms: 0.0001, duration: 0.05, at: time)
            let step = turn.tick(at: time)
            if step != .wait { return step }
        }
        return .wait
    }

    func testPauseSendsLatestPartialWithoutFinalExactlyOnce() {
        var turn = spoken("查看")
        XCTAssertEqual(silence(&turn, frames: 12), .wait)
        XCTAssertEqual(turn.transcript("查看这一页", at: 1.2), .wait)
        XCTAssertEqual(silence(&turn, frames: 2, after: 1.2), .wait)
        XCTAssertEqual(silence(&turn, frames: 2, after: 1.3), .send("查看这一页"))
        XCTAssertEqual(turn.transcript("查看这一页。", at: 1.5), .wait)
        XCTAssertEqual(turn.tick(at: 2.4), .wait)
        XCTAssertEqual(turn.failed(), .wait)
    }

    func testEarlyCompleteTextStillWaitsForActualSilence() {
        var turn = spoken("好。")
        XCTAssertEqual(turn.tick(at: 1.5), .wait, "Wall-clock time alone is not silence")
        turn.meter(rms: 0.05, duration: 0.1, at: 1.6)
        XCTAssertEqual(silence(&turn, frames: 14, after: 1.6), .wait)
        XCTAssertEqual(turn.transcript("好的，继续。", at: 2.35), .wait)
        XCTAssertEqual(silence(&turn, frames: 2, after: 2.35), .send("好的，继续。"))
    }

    func testLateTextAfterPauseSendsImmediately() {
        var turn = spoken("")
        XCTAssertEqual(silence(&turn), .finish)
        XCTAssertEqual(turn.transcript("……", at: 1.48), .wait)
        XCTAssertEqual(turn.transcript("  下一步  ", at: 1.5), .send("下一步"))
        XCTAssertEqual(turn.transcript("下一步。", at: 1.7), .wait)
        XCTAssertEqual(turn.tick(at: 8), .wait)
    }

    func testRecognitionRollbackCannotDropLeadingOrTrailingWords() {
        for (full, shortened) in [("不要保存草稿", "保存草稿。"), ("填写名字，不要保存", "填写名字。"),
                                  ("Leave everything unchanged", "everything unchanged.")] {
            var turn = spoken(full)
            XCTAssertEqual(turn.transcript(shortened, at: 1.1), .wait)
            XCTAssertEqual(turn.preview, full)
            XCTAssertEqual(silence(&turn, after: 1.1), .send(full))
        }
    }

    func testShorterRevisionReplacesPreviousHypothesis() {
        var turn = spoken("帮我保存草稿")
        XCTAssertEqual(turn.transcript("不要保存", at: 0.7), .wait)
        XCTAssertEqual(turn.preview, "不要保存")
        XCTAssertEqual(silence(&turn, after: 0.7), .send("不要保存"))
    }

    func testDelayedQuietBufferIsNotARealPauseAndMoreSpeechResetsSilence() {
        var turn = spoken()
        turn.meter(rms: 0.0001, duration: 0.04, at: 1.6)
        XCTAssertEqual(turn.tick(at: 1.6), .wait)
        XCTAssertEqual(silence(&turn, frames: 14, after: 1.6), .wait)
        turn.meter(rms: 0.04, duration: 0.05, at: 2.35)
        XCTAssertEqual(turn.transcript("查看这一页的下一栏", at: 2.4), .wait)
        XCTAssertEqual(silence(&turn, frames: 15, after: 2.4), .wait)
        XCTAssertEqual(silence(&turn, frames: 1, after: 3.15), .send("查看这一页的下一栏"))
    }

    func testShortSpokenAnswerAndHardStopAreDistinct() {
        for text in ["好", "1", "请查看，"] {
            var answer = spoken(text)
            XCTAssertEqual(silence(&answer), .send(text))
        }
        var long = spoken("未说完")
        long.meter(rms: 0.04, duration: 0.1, at: 50.1)
        XCTAssertEqual(long.tick(at: 50.1), .edit)
        XCTAssertEqual(long.preview, "未说完")
        XCTAssertEqual(long.transcript("未说完", at: 51), .wait)
    }

    func testSilenceAndDisconnectedDeviceCannotSend() {
        var silent = SkydiveUtterance()
        silent.meter(rms: 0, duration: 1, at: 2)
        XCTAssertEqual(silent.transcript("意外结果", at: 2), .wait)
        XCTAssertTrue(silent.preview.isEmpty)
        XCTAssertEqual(silence(&silent, frames: 1, after: 18), .empty)
        var lost = spoken()
        XCTAssertEqual(lost.tick(at: 4), .interrupted)
        XCTAssertEqual(lost.transcript("查看这一页", at: 4.1), .wait)
    }

    func testNoUsableWordsOrInterruptionNeverSend() {
        for text in ["", "  ", "……", "，、："] {
            var turn = spoken(text)
            XCTAssertEqual(silence(&turn), .finish)
            XCTAssertEqual(turn.tick(at: 7.6), .empty)
            XCTAssertEqual(turn.transcript("迟到的内容", at: 8), .wait)
        }
        var failed = spoken("不填写")
        XCTAssertEqual(failed.failed(), .interrupted)
        XCTAssertEqual(failed.preview, "不填写")
        XCTAssertEqual(silence(&failed), .wait)
        XCTAssertEqual(failed.transcript("填写", at: 2), .wait)
        var waiting = spoken("")
        XCTAssertEqual(silence(&waiting), .finish)
        XCTAssertEqual(waiting.failed(), .interrupted)
        XCTAssertEqual(waiting.transcript("迟到的内容", at: 2), .wait)
    }

    @MainActor func testXCTestCannotActivateHardwareOrSendACommand() async {
        let voice = SkydiveSpeech()
        voice.begin(onDraft: { _ in XCTFail("Unexpected draft") }) { _ in XCTFail("Unexpected submission") }
        XCTAssertFalse(voice.active)
        voice.cancel()
        XCTAssertEqual(voice.stage, .idle)
        XCTAssertTrue(voice.preview.isEmpty)
    }
}
