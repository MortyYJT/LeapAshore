import XCTest
@testable import LeapAshoreDesktop

final class SkydiveSpeechTests: XCTestCase {
    private func spoken(_ partial: String = "查看这一页") -> SkydiveUtterance {
        var turn = SkydiveUtterance()
        for tick in 1...6 {
            turn.meter(rms: 0.04, duration: 0.1, at: Double(tick) / 10)
        }
        turn.partial(partial, at: 0.7)
        return turn
    }

    private func paused(_ partial: String = "查看这一页") -> SkydiveUtterance {
        var turn = spoken(partial)
        turn.meter(rms: 0.0001, duration: 0.1, at: 2.4)
        XCTAssertEqual(turn.tick(at: 2.4), .finish)
        return turn
    }

    func testPauseRequestsFinalAndSendsItOnlyOnce() {
        var turn = paused()
        XCTAssertEqual(turn.tick(at: 2.8), .wait)
        XCTAssertEqual(turn.final("查看这一页。", confidence: 0.91, at: 3), .send("查看这一页。"))
        XCTAssertEqual(turn.final("另一条", confidence: 0.99, at: 3.1), .wait)
        XCTAssertEqual(turn.tick(at: 12), .wait)
    }

    func testSpeakingAgainAndLatePartialPostponeEnd() {
        var turn = spoken()
        turn.meter(rms: 0.05, duration: 0.1, at: 1.5)
        XCTAssertEqual(turn.tick(at: 2.1), .wait)
        turn.partial("查看这一页的下一栏", at: 2.6)
        turn.meter(rms: 0.0001, duration: 0.1, at: 3.1)
        XCTAssertEqual(turn.tick(at: 3.1), .wait)
        turn.meter(rms: 0.0001, duration: 0.1, at: 4.4)
        XCTAssertEqual(turn.tick(at: 4.4), .finish)
    }

    func testShortSpokenAnswerAndHardStopAreDistinct() {
        var answer = spoken("好")
        answer.meter(rms: 0.0001, duration: 0.1, at: 1.6)
        XCTAssertEqual(answer.final("好。", confidence: 0.88, at: 1.7), .send("好。"))
        var long = spoken("未说完")
        long.meter(rms: 0.04, duration: 0.1, at: 50.1)
        XCTAssertEqual(long.tick(at: 50.1), .edit)
        XCTAssertEqual(long.preview, "未说完")
        XCTAssertEqual(long.final("未说完", confidence: 0.99, at: 51), .wait)
    }

    func testSilenceAndDisconnectedDeviceCannotSend() {
        var silent = SkydiveUtterance()
        silent.meter(rms: 0, duration: 1, at: 2)
        XCTAssertEqual(silent.final("意外结果", confidence: 1, at: 2), .edit)
        var lost = spoken()
        XCTAssertEqual(lost.tick(at: 4), .interrupted)
        XCTAssertEqual(lost.final("查看这一页", confidence: 1, at: 4.1), .wait)
        var idle = SkydiveUtterance()
        idle.meter(rms: 0, duration: 0.1, at: 18)
        XCTAssertEqual(idle.tick(at: 18), .empty)
    }

    func testTimeoutAndErrorsKeepPartialAsDraft() {
        var waiting = paused("不要修改")
        XCTAssertEqual(waiting.tick(at: 10), .edit)
        XCTAssertEqual(waiting.preview, "不要修改")
        XCTAssertEqual(waiting.final("修改", confidence: 1, at: 11), .wait)
        var failed = paused("不填写")
        XCTAssertEqual(failed.failed(), .interrupted)
        XCTAssertEqual(failed.preview, "不填写")
        XCTAssertEqual(failed.final("填写", confidence: 1, at: 3), .wait)
    }

    func testBrokenAndLowConfidenceRecognitionNeverSent() {
        for text in ["", "……", "1、", "请查看，", "请帮我...", "请查看：", "text—"] {
            var turn = paused()
            XCTAssertEqual(turn.final(text, confidence: 0.99, at: 3), .edit)
        }
        var low = paused()
        XCTAssertEqual(low.final("内容", confidence: 0.03, at: 3), .edit)
        var shortened = paused("填写名字，不要保存")
        XCTAssertEqual(shortened.final("填写名字。", confidence: 0.99, at: 3), .edit)
        XCTAssertEqual(shortened.preview, "填写名字，不要保存")
        var omitted = paused("不要保存草稿")
        XCTAssertEqual(omitted.final("保存草稿。", confidence: 0.99, at: 3), .edit)
        XCTAssertEqual(omitted.preview, "不要保存草稿")
        var cutOff = spoken()
        XCTAssertEqual(cutOff.final("查看这一页", confidence: 0.99, at: 0.7), .edit)
    }

    @MainActor func testXCTestCannotActivateHardwareOrStartAnotherTurn() async {
        let voice = SkydiveSpeech()
        voice.begin(onDraft: { _ in XCTFail("Unexpected draft") }) { _ in XCTFail("Unexpected submission") }
        XCTAssertFalse(voice.active)
        voice.speak("合成测试") { XCTFail("Unexpected microphone restart") }
        XCTAssertFalse(voice.speaking)
        voice.cancel()
        XCTAssertEqual(voice.stage, .idle)
        XCTAssertTrue(voice.preview.isEmpty)
    }
}
