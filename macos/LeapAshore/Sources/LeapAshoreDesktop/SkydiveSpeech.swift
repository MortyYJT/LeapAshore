import AVFoundation
import AppKit
import Observation
import Speech

/// Partial results live outside the draft. Only an explicit finish can insert text.
@MainActor @Observable final class SkydiveSpeech {
    enum Stage { case idle, requesting, listening, finishing, review }
    private(set) var stage = Stage.idle
    private(set) var preview = ""
    private(set) var error = ""
    private(set) var started = Date()
    private(set) var level: Float = 0
    var active: Bool { stage != .idle }

    @ObservationIgnored private var token = UUID()
    @ObservationIgnored private var recognizer: SFSpeechRecognizer?
    @ObservationIgnored private var recognition: SFSpeechRecognitionTask?
    @ObservationIgnored private var request: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var timeout: Task<Void, Never>?
    @ObservationIgnored private var accept: ((String) -> Void)?

    static func inserting(_ text: String, into draft: String, at caret: Int) -> String {
        guard caret >= 0, caret <= draft.utf16.count,
            let range = Range(NSRange(location: caret, length: 0), in: draft),
            range.lowerBound.utf16Offset(in: draft) == caret,
            range.lowerBound == draft.endIndex || draft.indices.contains(range.lowerBound)
        else { return draft + text }
        return draft.replacingCharacters(in: range, with: text)
    }

    func begin(language: String, accept: @escaping (String) -> Void) {
        guard !active else { return }
        error = ""
        stage = .requesting
        self.accept = accept
        let stamp = token
        Task { @MainActor [weak self] in
            guard let self, stamp == token else { return }
            let granted = await AVCaptureDevice.requestAccess(for: .audio)
            guard stamp == token else { return }
            guard granted else { return fail("请在系统设置的“隐私与安全性”中允许访问麦克风。") }
            let authorization = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
            guard stamp == token else { return }
            guard authorization == .authorized else {
                return fail("请在系统设置的“隐私与安全性”中允许语音识别。")
            }
            startAudio(language: language, stamp: stamp)
        }
    }

    private func startAudio(language: String, stamp: UUID) {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)),
            recognizer.supportsOnDeviceRecognition, recognizer.isAvailable
        else { return fail("本机暂时无法识别此语言。请换一种听写语言或用文字输入。") }
        guard AVCaptureDevice.default(for: .audio) != nil else {
            return fail("未检测到麦克风。请检查输入设备。")
        }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else { return fail("麦克风暂不可用。") }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        request.addsPunctuation = true
        self.recognizer = recognizer
        self.request = request
        self.engine = engine
        input.installTap(
            onBus: 0, bufferSize: 2048, format: format,
            block: Self.tap(request) { [weak self] power in
                guard let self, token == stamp, stage == .listening else { return }
                self.level = power
            })
        engine.prepare()
        do { try engine.start() } catch {
            return fail("无法启动麦克风，请检查设备是否被占用。")
        }
        started = Date()
        stage = .listening
        recognition = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let terminal = result?.isFinal == true || error != nil
            Task { @MainActor in
                guard let self, stamp == self.token, self.stage == .listening || self.stage == .finishing else {
                    return
                }
                if let text, !text.trim.isEmpty { self.preview = text }
                if terminal { self.receiveFinal() }
            }
        }
    }

    // The audio graph calls its tap on a real-time thread, never on the main actor.
    private nonisolated static func tap(
        _ request: SFSpeechAudioBufferRecognitionRequest, meter: @escaping @MainActor (Float) -> Void
    ) -> AVAudioNodeTapBlock {
        { buffer, _ in
            request.append(buffer)
            guard let samples = buffer.floatChannelData?.pointee else { return }
            var peak: Float = 0
            for i in stride(from: 0, to: Int(buffer.frameLength), by: 16) {
                peak = max(peak, abs(samples[i]))
            }
            let power = min(peak * 6, 1)
            Task { @MainActor in meter(power) }
        }
    }

    private func stopAudio() {
        guard let engine else { return }
        self.engine = nil
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        level = 0
    }

    func finish() {
        if stage == .review {
            deliver()
        } else if stage == .listening {
            stage = .finishing
            stopAudio()
            let stamp = token
            timeout = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(6)) } catch { return }
                guard let self, stamp == token, stage == .finishing else { return }
                receiveFinal()
            }
        }
    }

    private func receiveFinal() {
        stopAudio()
        guard !preview.trim.isEmpty else { return fail("没听清，请重试或用文字输入。") }
        if stage == .finishing {
            deliver()
        } else {
            stage = .review
        }
    }

    private func deliver() {
        let callback = accept
        let text = preview
        cancel()
        callback?(text)
    }

    private func fail(_ note: String) {
        cancel()
        error = note
    }

    func cancel() {
        token = UUID()
        timeout?.cancel()
        timeout = nil
        stopAudio()
        recognition?.cancel()
        recognition = nil
        recognizer = nil
        request = nil
        accept = nil
        stage = .idle
        preview = ""
        error = ""
    }
}
