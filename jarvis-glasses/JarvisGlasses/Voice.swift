// Голос: распознавание речи (микрофон очков) и озвучка ответа (динамики очков).
// Очки подключены к iPhone как Bluetooth-гарнитура, поэтому звук идёт через них сам.

import AVFoundation
import Speech

enum VoiceError: LocalizedError {
    case notAuthorized
    case unavailable

    var errorDescription: String? {
        switch self {
        case .notAuthorized: return "Разрешите микрофон и распознавание речи в Настройках iPhone → Джарвис."
        case .unavailable: return "Распознавание речи сейчас недоступно."
        }
    }
}

@MainActor
final class SpeechListener {
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "ru-RU"))
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?

    static func requestPermissions() async -> Bool {
        let speech = await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0 == .authorized) }
        }
        let mic = await AVAudioApplication.requestRecordPermission()
        return speech && mic
    }

    static func configureAudioSession() throws {
        let audio = AVAudioSession.sharedInstance()
        // HFP — режим гарнитуры: и микрофон, и динамик очков.
        try audio.setCategory(.playAndRecord, mode: .default, options: [.allowBluetoothHFP, .defaultToSpeaker])
        try audio.setActive(true)
        if let glasses = audio.availableInputs?.first(where: { $0.portType == .bluetoothHFP }) {
            try? audio.setPreferredInput(glasses)
        }
    }

    /// Слушает одну фразу. Заканчивает после 1,5 с тишины или через 20 с. Пустая строка — ничего не сказали.
    func listenOnce(silence: TimeInterval = 1.5, maxDuration: TimeInterval = 20) async throws -> String {
        guard let recognizer, recognizer.isAvailable else { throw VoiceError.unavailable }
        try Self.configureAudioSession()

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        self.request = request

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }
        engine.prepare()
        try engine.start()

        defer { stop() }

        return await withCheckedContinuation { (cont: CheckedContinuation<String, Never>) in
            var text = ""
            var finished = false
            var silenceTimer: Task<Void, Never>?
            let finish: @MainActor () -> Void = {
                guard !finished else { return }
                finished = true
                silenceTimer?.cancel()
                cont.resume(returning: text.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            let armSilence: @MainActor (TimeInterval) -> Void = { delay in
                silenceTimer?.cancel()
                silenceTimer = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(delay))
                    if !Task.isCancelled { finish() }
                }
            }
            armSilence(6)  // если вообще ничего не сказали — через 6 с выходим
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(maxDuration))
                finish()
            }
            self.task = recognizer.recognitionTask(with: request) { result, error in
                Task { @MainActor in
                    if let result {
                        text = result.bestTranscription.formattedString
                        if result.isFinal { finish() } else { armSilence(silence) }
                    }
                    if error != nil { finish() }
                }
            }
        }
    }

    func stop() {
        if engine.isRunning {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
    }
}

@MainActor
final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    private let synth = AVSpeechSynthesizer()
    private var continuation: CheckedContinuation<Void, Never>?

    override init() {
        super.init()
        synth.delegate = self
    }

    func say(_ text: String) async {
        stop()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "ru-RU")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 1.05
        await withCheckedContinuation { cont in
            continuation = cont
            synth.speak(utterance)
        }
    }

    func stop() {
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        continuation?.resume()
        continuation = nil
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.continuation?.resume()
            self.continuation = nil
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.continuation?.resume()
            self.continuation = nil
        }
    }
}
