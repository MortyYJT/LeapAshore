import AVFoundation
import AppKit
import Observation
import Speech

/// A turn ends on measured silence, independently of when Speech emits text.
/// The first usable transcript after that pause wins, at most once.
struct SkydiveUtterance {
    enum Step: Equatable {
        case wait, finish, empty, interrupted, edit, send(String)
    }

    private(set) var preview = ""
    private var lastAudio: TimeInterval = 0
    private var quietDuration: TimeInterval = 0
    private var voiceDuration: TimeInterval = 0
    private var noise: Float = 0.0005
    private var finishing: TimeInterval?
    private var closed = false

    mutating func meter(rms: Float, duration: TimeInterval, at time: TimeInterval) {
        guard !closed, finishing == nil, rms.isFinite, duration.isFinite, duration > 0 else { return }
        lastAudio = time
        // Track the quiet floor slowly upward, quickly downward. One loud
        // transient must not turn silence into an accepted command.
        noise = min(rms, min(0.01, noise * 1.04 + 0.00001))
        if rms > max(0.0015, noise * 2) {
            voiceDuration += min(duration, 0.1)
            quietDuration = 0
        } else {
            // Main-actor delivery may be delayed. Count only actual quiet samples.
            quietDuration += duration
        }
    }

    mutating func transcript(_ text: String, at time: TimeInterval) -> Step {
        guard !closed else { return .wait }
        let value = text.trim
        let words = value.filter { $0.isLetter || $0.isNumber }
        let previous = preview.filter { $0.isLetter || $0.isNumber }
        // Protect a clipped beginning or ending. A different, shorter revision
        // is still the latest hypothesis and must replace the previous one.
        let clipped = previous.count > words.count && (previous.hasPrefix(words) || previous.hasSuffix(words))
        if voiceDuration > 0, !words.isEmpty, !clipped {
            preview = value
        }
        return tick(at: time)
    }

    mutating func tick(at time: TimeInterval) -> Step {
        guard !closed else { return .wait }
        if let finishing {
            if time - finishing >= 6 {
                closed = true
                return .empty
            }
            guard !preview.isEmpty else { return .wait }
        } else {
            if time > 2, time - lastAudio > 1.2 { return failed() }
            if time >= 50 || (time >= 15 && preview.isEmpty) {
                closed = true
                return preview.isEmpty ? .empty : .edit
            }
            guard voiceDuration >= 0.16, quietDuration >= 0.78 else { return .wait }
            if preview.isEmpty {
                // Flush only when the recognizer has not yet produced any words.
                finishing = time
                return .finish
            }
        }
        closed = true
        return .send(preview)
    }

    mutating func failed() -> Step {
        guard !closed else { return .wait }
        closed = true
        return .interrupted
    }
}

@MainActor @Observable final class SkydiveSpeech {
    enum Stage { case idle, requesting, listening, finishing }
    private(set) var stage = Stage.idle
    private(set) var preview = ""
    private(set) var error = ""
    private(set) var started = Date()
    private(set) var level: Float = 0
    private(set) var speaking = false
    var active: Bool { stage != .idle }

    @ObservationIgnored private var token = UUID()
    @ObservationIgnored private var recognizer: SFSpeechRecognizer?
    @ObservationIgnored private var recognition: SFSpeechRecognitionTask?
    @ObservationIgnored private var request: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var deviceObserver: NSObjectProtocol?
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var accept: ((String) -> Void)?
    @ObservationIgnored private var onDraft: ((String) -> Void)?
    @ObservationIgnored private var turn = SkydiveUtterance()
    @ObservationIgnored private var origin: TimeInterval = 0
    @ObservationIgnored private var speaker: AVSpeechSynthesizer?
    @ObservationIgnored private var playback: SkydivePlayback?
    @ObservationIgnored private var quietUntil = ContinuousClock.now
    @ObservationIgnored private var needsVoiceRetry = false

    private var elapsed: TimeInterval { ProcessInfo.processInfo.systemUptime - origin }

    private static var testing: Bool {
        #if LEAP_UI_TEST
        return true
        #else
        let info = ProcessInfo.processInfo
        return info.processName == "xctest" || info.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil || Bundle.main.bundleURL.pathExtension == "xctest"
        #endif
    }

    static func inserting(_ text: String, into draft: String, at caret: Int) -> String {
        guard caret >= 0, caret <= draft.utf16.count,
            let range = Range(NSRange(location: caret, length: 0), in: draft),
            range.lowerBound.utf16Offset(in: draft) == caret,
            range.lowerBound == draft.endIndex || draft.indices.contains(range.lowerBound)
        else { return draft + text }
        return draft.replacingCharacters(in: range, with: text)
    }

    func begin(
        language: String = "zh-CN", onDraft: ((String) -> Void)? = nil, accept: @escaping (String) -> Void
    ) {
        guard !active, !speaking, !Self.testing else { return }
        cancel()
        needsVoiceRetry = false
        stage = .requesting
        self.accept = accept
        self.onDraft = onDraft
        guard Self.hasInput else { return fail("麦克风不可用，请直接打字。") }
        let stamp = token
        let ready = quietUntil
        timer = Task { @MainActor [weak self] in
            do { try await Task.sleep(until: ready, clock: .continuous) } catch { return }
            guard self?.token == stamp else { return }
            let granted = await AVCaptureDevice.requestAccess(for: .audio)
            guard self?.token == stamp else { return }
            guard granted else {
                self?.fail("麦克风未获授权。可以直接打字，或在系统设置的“隐私与安全性”中允许访问。")
                return
            }
            let status = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
            guard self?.token == stamp else { return }
            guard status == .authorized else {
                self?.fail("语音识别未获授权。可以直接打字，或在系统设置的“隐私与安全性”中允许访问。")
                return
            }
            self?.startAudio(language: language, stamp: stamp)
        }
    }

    private var permitted: Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
            && SFSpeechRecognizer.authorizationStatus() == .authorized
    }

    private static var hasInput: Bool {
        guard let device = AVCaptureDevice.default(for: .audio) else { return false }
        return device.isConnected && !device.isSuspended
    }

    private func startAudio(language: String, stamp: UUID) {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)),
            recognizer.supportsOnDeviceRecognition, recognizer.isAvailable
        else { return fail("本机暂时无法识别此语言。请换一种语言或直接打字。") }
        guard permitted, Self.hasInput else { return fail("麦克风不可用，请直接打字。") }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        for format in [input.inputFormat(forBus: 0), input.outputFormat(forBus: 0)] {
            guard format.channelCount > 0, format.sampleRate.isFinite, format.sampleRate > 0 else {
                return fail("麦克风不可用，请直接打字。")
            }
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        request.addsPunctuation = true
        self.recognizer = recognizer
        self.request = request
        self.engine = engine
        input.installTap(
            onBus: 0, bufferSize: 2048, format: nil,
            block: Self.tap(request) { [weak self] rms, duration in
                guard let self, token == stamp, stage == .listening else { return }
                level = min(rms * 18, 1)
                let now = elapsed
                turn.meter(rms: rms, duration: duration, at: now)
                receive(turn.tick(at: now))
            })
        engine.prepare()
        do { try engine.start() } catch {
            return fail("无法启动麦克风，请检查设备或直接打字。")
        }
        started = Date()
        origin = ProcessInfo.processInfo.systemUptime
        stage = .listening
        deviceObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.token == stamp, self.stage == .listening else { return }
                self.fail("音频设备已变化，请检查听写内容或直接打字。")
            }
        }
        recognizer.queue = .main
        recognition = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString ?? ""
            let failed = error != nil
            Task { @MainActor in
                guard let self, stamp == self.token, self.stage == .listening || self.stage == .finishing else {
                    return
                }
                if failed { self.receive(self.turn.failed()) }
                else { self.receive(self.turn.transcript(text, at: self.elapsed)) }
            }
        }
        timer = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
                guard let self, token == stamp else { return }
                guard permitted, stage != .listening || self.engine?.isRunning == true else {
                    return fail("麦克风或语音识别已中断，请直接打字。")
                }
                receive(turn.tick(at: elapsed))
            }
        }
    }

    // Only a scalar level and duration cross to the main actor. Audio stays in Apple Speech.
    private nonisolated static func tap(
        _ request: SFSpeechAudioBufferRecognitionRequest, meter: @escaping @MainActor (Float, TimeInterval) -> Void
    ) -> AVAudioNodeTapBlock {
        { buffer, _ in
            request.append(buffer)
            guard let samples = buffer.floatChannelData?.pointee, buffer.frameLength > 0,
                  buffer.format.sampleRate > 0 else { return }
            var energy: Float = 0
            let count = Int(buffer.frameLength)
            for i in stride(from: 0, to: count, by: 8) { energy += samples[i] * samples[i] }
            let rms = sqrt(energy / Float((count + 7) / 8))
            let duration = Double(count) / buffer.format.sampleRate
            Task { @MainActor in meter(rms, duration) }
        }
    }

    private func stopAudio() {
        if let deviceObserver { NotificationCenter.default.removeObserver(deviceObserver) }
        deviceObserver = nil
        guard let engine else { return }
        self.engine = nil
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        level = 0
    }

    private func receive(_ step: SkydiveUtterance.Step) {
        if preview != turn.preview { preview = turn.preview }
        switch step {
        case .wait: break
        case .finish:
            stage = .finishing
            stopAudio()
        case .empty: fail("没有听到内容，请再试一次或直接打字。")
        case .interrupted: fail("本机听写已中断，请检查文字。没有发送。")
        case .edit: fail("没听完整，请补充或直接打字。没有发送。")
        case .send(let text):
            guard permitted, Self.hasInput, stage == .finishing || engine?.isRunning == true else {
                return fail("麦克风或语音识别已中断，没有发送。")
            }
            let callback = accept
            cancel()
            callback?(text)
        }
    }

    private func fail(_ note: String) {
        let text = preview
        let edit = onDraft
        cancel()
        // A later question must not reopen an unavailable microphone after a
        // typed answer. Only an explicit new listening turn clears this flag.
        needsVoiceRetry = true
        error = note
        if let edit, !text.isEmpty { edit(text) } else { preview = text }
    }

    func cancel() {
        token = UUID()
        timer?.cancel()
        timer = nil
        stopAudio()
        recognition?.cancel()
        recognition = nil
        recognizer = nil
        request = nil
        accept = nil
        onDraft = nil
        stage = .idle
        turn = SkydiveUtterance()
        preview = ""
        error = ""
        if speaking { quietUntil = .now + .milliseconds(350) }
        speaking = false
        speaker?.delegate = nil
        speaker?.stopSpeaking(at: .immediate)
        speaker = nil
        playback = nil
    }

    func speak(_ text: String, language: String = "zh-CN", then: @escaping () -> Void = {}) {
        guard !active, !needsVoiceRetry, !Self.testing else { return }
        cancel()
        let value = text.trim
        guard !value.isEmpty, value.count <= 120,
              let voice = AVSpeechSynthesisVoice.speechVoices().first(where: {
                  $0.language == language && $0.identifier.hasPrefix("com.apple.") && $0.voiceTraits.isEmpty
              })
        else { then(); return }
        let stamp = token
        let speaker = AVSpeechSynthesizer()
        let utterance = AVSpeechUtterance(string: value)
        utterance.voice = voice
        playback = SkydivePlayback { [weak self] finished in
            guard let self, token == stamp, speaking else { return }
            guard finished else { return cancel() }
            timer?.cancel()
            timer = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                guard let self, token == stamp, speaking else { return }
                speaking = false
                cancel()
                then()
            }
        }
        speaking = true
        self.speaker = speaker
        speaker.delegate = playback
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(45)) } catch { return }
            guard let self, token == stamp, speaking else { return }
            cancel()
        }
        speaker.speak(utterance)
    }
}

@MainActor private final class SkydivePlayback: NSObject, AVSpeechSynthesizerDelegate {
    private let end: @MainActor (Bool) -> Void
    init(_ end: @escaping @MainActor (Bool) -> Void) { self.end = end }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in self?.end(true) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in self?.end(false) }
    }
}
