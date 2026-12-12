// Джарвис для очков Meta: спросите голосом «что это?» — очки сделают снимок,
// сервер Джарвиса на oldmac ответит, ответ прозвучит в динамиках очков.

import MWDATCore
import SwiftUI

@main
struct JarvisGlassesApp: App {
    @StateObject private var glasses: GlassesController
    @StateObject private var assistant: Assistant

    init() {
        do {
            try Wearables.configure()
        } catch {
            NSLog("[Jarvis] Не удалось настроить Meta Wearables: \(error)")
        }
        let glasses = GlassesController()
        _glasses = StateObject(wrappedValue: glasses)
        _assistant = StateObject(wrappedValue: Assistant(glasses: glasses))
    }

    var body: some Scene {
        WindowGroup {
            ContentView(glasses: glasses, assistant: assistant)
                .onOpenURL { glasses.handleOpenURL($0) }
        }
    }
}
