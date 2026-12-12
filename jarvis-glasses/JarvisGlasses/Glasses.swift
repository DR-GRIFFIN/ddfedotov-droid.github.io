// Связь с очками через Meta Wearables Device Access Toolkit:
// регистрация в Meta AI → сессия → камера → снимок по запросу.

import Foundation
import MWDATCamera
import MWDATCore
import UIKit

@MainActor
final class GlassesController: ObservableObject {
    @Published private(set) var isRegistered = false
    @Published private(set) var sessionStatus = "не подключены"
    @Published private(set) var cameraReady = false
    @Published var lastError: String?

    private let wearables = Wearables.shared
    private var session: DeviceSession?
    private var camera: Camera?
    private let streamTokens = ListenerTokenBag()
    private var photoContinuation: CheckedContinuation<UIImage?, Never>?

    init() {
        Task { [weak self] in
            guard let self else { return }
            for await state in self.wearables.registrationStateStream() {
                self.isRegistered = (state == .registered)
            }
        }
    }

    // MARK: - Регистрация (один раз): открывает Meta AI, там нужно разрешить приложение

    func register() async {
        do {
            try await wearables.startRegistration()
        } catch {
            lastError = "Регистрация в Meta AI: \(error.localizedDescription)"
        }
    }

    func handleOpenURL(_ url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.queryItems?.contains(where: { $0.name == "metaWearablesAction" }) == true
        else { return }
        Task {
            do { _ = try await wearables.handleUrl(url) } catch { lastError = error.localizedDescription }
        }
    }

    // MARK: - Подключение: сессия + камера

    func connect() async {
        guard session == nil else { return }
        guard isRegistered else {
            lastError = "Сначала нажмите «Разрешить в Meta AI»."
            return
        }
        do {
            let newSession = try wearables.createSession(deviceSelector: AutoDeviceSelector(wearables: wearables))
            session = newSession
            let states = newSession.stateStream()  // подписываемся до start(), чтобы не пропустить переходы
            sessionStatus = "подключаюсь…"
            try newSession.start()
            Task { [weak self] in
                for await state in states {
                    guard let self else { return }
                    self.sessionStatus = Self.describe(state)
                    if state == .started {
                        await self.startCamera(on: newSession)
                    } else if state == .stopped {
                        self.teardown()
                        return
                    }
                }
            }
        } catch {
            session = nil
            sessionStatus = "не подключены"
            lastError = "Не удалось подключиться к очкам: \(error.localizedDescription)"
        }
    }

    func disconnect() {
        session?.stop()
    }

    private func startCamera(on session: DeviceSession) async {
        guard camera == nil else { return }
        do {
            if try await wearables.checkPermissionStatus(.camera) != .granted {
                guard try await wearables.requestPermission(.camera) == .granted else {
                    lastError = "Нет разрешения на камеру очков (его даёт приложение Meta AI)."
                    return
                }
            }
            // Видео нам не нужно, только снимки по запросу: минимальное разрешение и 2 кадра/с бережут батарею.
            let config = StreamConfiguration(videoCodec: .raw, resolution: .low, frameRate: 2)
            guard let newCamera = try session.addCamera(config: config) else {
                lastError = "Очки не дали доступ к камере. Попробуйте переподключить."
                return
            }
            camera = newCamera
            let stream = newCamera.stream
            stream.statePublisher.listen { [weak self] state in
                Task { @MainActor in self?.cameraReady = (state == .streaming) }
            }.store(in: streamTokens)
            stream.errorPublisher.listen { [weak self] error in
                Task { @MainActor in
                    self?.lastError = error.localizedDescription
                    self?.finishPhoto(nil)
                }
            }.store(in: streamTokens)
            stream.photoDataPublisher.listen { [weak self] photo in
                let image = UIImage(data: photo.data)
                Task { @MainActor in self?.finishPhoto(image) }
            }.store(in: streamTokens)
            stream.start()
        } catch {
            lastError = "Камера очков: \(error.localizedDescription)"
        }
    }

    private func teardown() {
        streamTokens.clear()
        camera?.stop()
        camera = nil
        session = nil
        cameraReady = false
        finishPhoto(nil)
    }

    // MARK: - Снимок

    /// Делает снимок камерой очков. nil — если очки не подключены или снимок не пришёл за 12 секунд.
    func capturePhoto() async -> UIImage? {
        guard cameraReady, let stream = camera?.stream, photoContinuation == nil else { return nil }
        return await withCheckedContinuation { continuation in
            photoContinuation = continuation
            if !stream.capturePhoto(format: .jpeg) {
                finishPhoto(nil)
                return
            }
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(12))
                self?.finishPhoto(nil)
            }
        }
    }

    private func finishPhoto(_ image: UIImage?) {
        photoContinuation?.resume(returning: image)
        photoContinuation = nil
    }

    private static func describe(_ state: some Equatable) -> String {
        switch String(describing: state) {
        case "starting": return "подключаюсь…"
        case "started": return "подключены"
        case "paused": return "на паузе"
        case "stopping": return "отключаюсь…"
        case "stopped": return "не подключены"
        default: return String(describing: state)
        }
    }
}
