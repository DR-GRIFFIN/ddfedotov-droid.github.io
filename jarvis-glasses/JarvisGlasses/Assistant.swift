// Ход разговора: слушаю → (снимок с очков) → спрашиваю Джарвиса → отвечаю голосом → снова слушаю.

import Foundation
import UIKit

@MainActor
final class Assistant: ObservableObject {
    enum Phase: Equatable {
        case idle, listening, thinking, speaking
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var lastQuestion = ""
    @Published private(set) var lastAnswer = ""
    @Published private(set) var lastPhoto: UIImage?
    @Published var lastError: String?

    /// Прикладывать снимок с камеры очков к каждому вопросу.
    @Published var useCamera = true
    /// После ответа слушать снова, пока вы не замолчите.
    @Published var conversationMode = true

    private let glasses: GlassesController
    private let listener = SpeechListener()
    private let speaker = Speaker()
    private let client = JarvisClient()
    private var loop: Task<Void, Never>?

    init(glasses: GlassesController) {
        self.glasses = glasses
    }

    var isBusy: Bool { phase != .idle }

    func start() {
        guard loop == nil else { return }
        lastError = nil
        loop = Task { [weak self] in
            await self?.run()
            self?.loop = nil
            self?.phase = .idle
        }
    }

    func stop() {
        loop?.cancel()
        listener.stop()
        speaker.stop()
        loop = nil
        phase = .idle
    }

    private func run() async {
        guard await SpeechListener.requestPermissions() else {
            lastError = VoiceError.notAuthorized.localizedDescription
            return
        }
        var rounds = 0
        repeat {
            rounds += 1
            phase = .listening
            let question: String
            do {
                question = try await listener.listenOnce()
            } catch {
                lastError = error.localizedDescription
                return
            }
            if Task.isCancelled || question.isEmpty { return }  // замолчали — разговор окончен
            lastQuestion = question
            if Self.isStopWord(question) { return }

            phase = .thinking
            var photo: UIImage?
            if useCamera, glasses.cameraReady {
                photo = await glasses.capturePhoto()
                lastPhoto = photo
            }
            if Task.isCancelled { return }

            let answer: String
            do {
                answer = try await client.ask(question, photo: photo).text
            } catch {
                answer = error.localizedDescription
                lastError = answer
            }
            lastAnswer = answer
            if Task.isCancelled { return }

            phase = .speaking
            await speaker.say(answer)
        } while conversationMode && !Task.isCancelled && rounds < 20
    }

    private static func isStopWord(_ text: String) -> Bool {
        let t = text.lowercased().trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
        return ["всё", "все", "стоп", "хватит", "спасибо", "пока"].contains(t)
    }
}
