import SwiftUI

struct ContentView: View {
    @ObservedObject var glasses: GlassesController
    @ObservedObject var assistant: Assistant
    @State private var showSettings = !Settings.isConfigured

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    glassesCard
                    talkButton
                    toggles
                    conversation
                    errors
                }
                .padding()
            }
            .navigationTitle("Джарвис")
            .toolbar {
                Button { showSettings = true } label: { Image(systemName: "gearshape") }
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
        }
    }

    private var glassesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Очки: \(glasses.sessionStatus)", systemImage: "eyeglasses")
                .font(.headline)
            if glasses.cameraReady {
                Label("Камера готова", systemImage: "camera.fill").foregroundStyle(.green)
            }
            HStack {
                if !glasses.isRegistered {
                    Button("Разрешить в Meta AI") { Task { await glasses.register() } }
                        .buttonStyle(.borderedProminent)
                } else if glasses.sessionStatus == "не подключены" {
                    Button("Подключить очки") { Task { await glasses.connect() } }
                        .buttonStyle(.borderedProminent)
                } else {
                    Button("Отключить", role: .destructive) { glasses.disconnect() }
                        .buttonStyle(.bordered)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private var talkButton: some View {
        Button {
            assistant.isBusy ? assistant.stop() : assistant.start()
        } label: {
            VStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 44))
                Text(caption).font(.headline)
            }
            .frame(maxWidth: .infinity, minHeight: 160)
        }
        .buttonStyle(.borderedProminent)
        .tint(assistant.isBusy ? .orange : .accentColor)
        .disabled(!Settings.isConfigured)
    }

    private var icon: String {
        switch assistant.phase {
        case .idle: return "mic.fill"
        case .listening: return "waveform"
        case .thinking: return "ellipsis.bubble"
        case .speaking: return "speaker.wave.2.fill"
        }
    }

    private var caption: String {
        switch assistant.phase {
        case .idle: return "Спросить Джарвиса"
        case .listening: return "Слушаю… (нажмите, чтобы остановить)"
        case .thinking: return "Думаю…"
        case .speaking: return "Отвечаю…"
        }
    }

    private var toggles: some View {
        VStack {
            Toggle("Показывать Джарвису, что я вижу", isOn: $assistant.useCamera)
            Toggle("Разговор: слушать снова после ответа", isOn: $assistant.conversationMode)
        }
    }

    @ViewBuilder private var conversation: some View {
        if !assistant.lastQuestion.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Вы: \(assistant.lastQuestion)").font(.body.weight(.medium))
                if let photo = assistant.lastPhoto {
                    Image(uiImage: photo).resizable().scaledToFit()
                        .frame(maxHeight: 220).clipShape(RoundedRectangle(cornerRadius: 12))
                }
                if !assistant.lastAnswer.isEmpty {
                    Text("Джарвис: \(assistant.lastAnswer)")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var errors: some View {
        if let error = assistant.lastError ?? glasses.lastError {
            Text(error).font(.footnote).foregroundStyle(.red)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var url = Settings.serverURL
    @State private var key = Settings.accessKey

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://oldmac.….ts.net", text: $url)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                    SecureField("Ключ доступа", text: $key)
                } header: {
                    Text("Сервер Джарвиса")
                } footer: {
                    Text("Адрес — из ./jarvis.sh funnel, ключ — из ./jarvis.sh key на oldmac. Ключ хранится в Связке ключей iPhone.")
                }
            }
            .navigationTitle("Настройки")
            .toolbar {
                Button("Готово") {
                    Settings.serverURL = url
                    Settings.accessKey = key
                    dismiss()
                }
            }
        }
    }
}
