import AVFAudio
import SwiftUI
import UIKit

@main
struct EvenPhraseApp: App {
    @UIApplicationDelegateAdaptor private var delegate: SettingsAppDelegate

    init() {
        #if DEBUG && targetEnvironment(simulator)
        VoiceSettings.configureSimulatorTestMode()
        #endif
    }

    var body: some Scene {
        WindowGroup { SettingsView() }
    }
}

private final class SettingsAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        shouldAllowExtensionPointIdentifier extensionPointIdentifier: UIApplication.ExtensionPointIdentifier
    ) -> Bool {
        extensionPointIdentifier != .keyboard
    }
}

private struct SettingsView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var selection = SpeechSelection()
    @State private var languages: [SpeechLanguage] = []
    @State private var openAIDelay = OpenAITranscriptionDelay.automatic
    @State private var features: [VoiceSettings.Feature: Bool] = [:]
    @State private var settingsError = false
    @State private var path: [SettingsDestination] = []
    private let settings = VoiceSettings()

    var body: some View {
        NavigationStack(path: $path) {
            Form {
                Section {
                    NavigationLink(value: SettingsDestination.keyboardSetup) {
                        Label("Keyboard Setup", systemImage: "keyboard")
                    }
                    .accessibilityIdentifier("keyboard-setup")
                }

                Section("Speech recognition") {
                    Picker("Provider", selection: providerChoice) {
                        ForEach(SpeechProvider.alphabetical) { provider in
                            Text(provider.title).tag(provider)
                        }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("speech-provider")

                    Picker("Model", selection: modelChoice) {
                        ForEach(selection.provider.models) { model in
                            Text(model.title).tag(model.id)
                        }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("speech-model")

                    NavigationLink("API Key", value: SettingsDestination.apiKey(selection.provider))
                        .accessibilityIdentifier("speech-credentials")
                }

                Section("Dictation") {
                    NavigationLink {
                        SpeechLanguagesView(model: selection.model, selection: $languages)
                    } label: {
                        LabeledContent("Speech Languages", value: languages.summary)
                    }
                    .accessibilityIdentifier("speech-languages")
                    Toggle("Live Preview", isOn: enabled(.livePreview))
                        .accessibilityIdentifier("speech-live-preview")
                    NavigationLink("Vocabulary Hints") { VocabularySettingsView() }
                }

                modelOptions

                Section {
                    Toggle("Auto-Capitalization", isOn: enabled(.autoCapitalization))
                        .accessibilityIdentifier("keyboard-auto-capitalization")
                    Toggle("Enable Caps Lock", isOn: enabled(.capsLock))
                        .accessibilityIdentifier("keyboard-caps-lock")
                    Toggle("“.” Shortcut", isOn: enabled(.periodShortcut))
                        .accessibilityIdentifier("keyboard-period-shortcut")
                    if UIDevice.current.userInterfaceIdiom == .phone {
                        Toggle("Character Preview", isOn: enabled(.characterPreview))
                            .accessibilityIdentifier("keyboard-character-preview")
                    }
                    Toggle("Key Sounds", isOn: enabled(.keySounds))
                        .accessibilityIdentifier("keyboard-key-sounds")
                    Toggle("Tap Haptics", isOn: enabled(.keyHaptics))
                        .accessibilityIdentifier("keyboard-key-haptics")
                    Toggle("Show Audio Level", isOn: enabled(.audioLevel))
                        .accessibilityIdentifier("keyboard-audio-level")
                } header: {
                    Text("Keyboard")
                } footer: {
                    AppInfoFooter()
                }
            }
            .navigationTitle("EvenPhrase")
            .navigationDestination(for: SettingsDestination.self) { destination in
                switch destination {
                case .keyboardSetup: KeyboardSetupView(provider: selection.provider)
                case .apiKey(let provider): ProviderCredentialsView(provider: provider)
                }
            }
            .onOpenURL { url in
                if let destination = SettingsDestination(url: url) {
                    reloadConfiguration()
                    path = [destination]
                } else if url == SettingsDestination.homeURL {
                    path.removeAll()
                }
            }
            .onAppear(perform: reloadConfiguration)
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { reloadConfiguration() }
            }
            .alert("Couldn’t save settings", isPresented: $settingsError) {
                Button("OK", role: .cancel) {}
            }
        }
    }

    @ViewBuilder
    private var modelOptions: some View {
        switch selection.provider {
        case .deepgram:
            Section {
                Toggle("Smart Formatting", isOn: enabled(.smartFormatting))
            } header: {
                Text("Nova-3 Options")
            } footer: {
                Text("Apply Deepgram’s formatting for numbers, dates, and other structured text.")
            }
        case .openAI:
            Section {
                Picker("Transcription Delay", selection: delayChoice) {
                    ForEach(OpenAITranscriptionDelay.allCases) { delay in
                        Text(delay.title).tag(delay)
                    }
                }
            } header: {
                Text("GPT-Live-Transcribe Options")
            } footer: {
                Text("A higher delay gives OpenAI more audio context before it returns text.")
            }
        case .soniox:
            EmptyView()
        }
    }

    private var providerChoice: Binding<SpeechProvider> {
        Binding(get: { selection.provider }, set: { provider in
            if provider != selection.provider {
                updateSelection(SpeechSelection(provider: provider))
            }
        })
    }

    private var modelChoice: Binding<String> {
        Binding(get: { selection.model.id }, set: { modelID in
            updateSelection(SpeechSelection(provider: selection.provider, modelID: modelID))
        })
    }

    private var delayChoice: Binding<OpenAITranscriptionDelay> {
        Binding(get: { openAIDelay }, set: { delay in
            do {
                try settings.setOpenAITranscriptionDelay(delay)
                openAIDelay = delay
            } catch {
                settingsError = true
            }
        })
    }

    private func enabled(_ feature: VoiceSettings.Feature) -> Binding<Bool> {
        Binding(get: { features[feature] ?? settings.isEnabled(feature) }, set: { enabled in
            do {
                try settings.setEnabled(enabled, for: feature)
                features[feature] = enabled
            } catch {
                settingsError = true
            }
        })
    }

    private func reloadConfiguration() {
        selection = settings.speechSelection
        languages = settings.languages(for: selection.model)
        openAIDelay = settings.openAITranscriptionDelay
        features = Dictionary(uniqueKeysWithValues: VoiceSettings.Feature.allCases.map { ($0, settings.isEnabled($0)) })
    }

    private func updateSelection(_ selection: SpeechSelection) {
        do {
            try settings.setSpeechSelection(selection)
            self.selection = selection
            languages = settings.languages(for: selection.model)
        } catch {
            settingsError = true
        }
    }
}

private struct AppInfoFooter: View {
    var body: some View {
        let bundle = Bundle.main
        VStack(spacing: 4) {
            if let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                if let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
                    Text("Version \(version) (\(build))")
                } else {
                    Text("Version \(version)")
                }
            }
            if let copyright = bundle.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String {
                Text(verbatim: copyright)
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
    }
}

private struct SpeechLanguagesView: View {
    let model: SpeechModel
    @Binding var selection: [SpeechLanguage]
    @State private var search = ""
    @State private var settingsError = false
    private let settings = VoiceSettings()

    var body: some View {
        List {
            if search.isEmpty, model.supportsAutoDetect {
                Section {
                    row("Auto-detect", selected: selection.isEmpty) { changeLanguage(nil) }
                        .accessibilityIdentifier("language-auto")
                } footer: {
                    Text("The model detects languages from your speech.")
                }
            }

            Section {
                ForEach(matchingLanguages) { language in
                    let isSelected = selection.contains(language)
                    row(language.title, flag: language.flag, selected: isSelected) { changeLanguage(language) }
                        .disabled(isSelected && selection.count == 1 && !model.supportsAutoDetect)
                        .accessibilityIdentifier("language-\(language.id)")
                }
            } header: {
                Text("Preferred Languages")
            } footer: {
                Text("Select the languages you expect to speak. These choices guide \(model.title)’s recognition.")
            }
        }
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search languages")
        .navigationTitle("Speech Languages")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Couldn’t save languages", isPresented: $settingsError) {
            Button("OK", role: .cancel) {}
        }
    }

    private var matchingLanguages: [SpeechLanguage] {
        guard !search.isEmpty else { return model.languages }
        return model.languages.filter { $0.title.localizedCaseInsensitiveContains(search) }
    }

    private func row(_ title: String, flag: String? = nil, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                if let flag {
                    Text(flag)
                        .accessibilityHidden(true)
                }
                Text(title)
                Spacer()
                if selected {
                    Image(systemName: "checkmark")
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func changeLanguage(_ language: SpeechLanguage?) {
        do {
            if let language {
                selection = try settings.toggleLanguage(language, for: model)
            } else {
                selection = try settings.setLanguages([], for: model)
            }
        } catch {
            settingsError = true
        }
    }
}

private struct VocabularySettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var enabled = false
    @State private var terms = ""
    @State private var errorMessage: String?
    private let settings = VoiceSettings()

    var body: some View {
        Form {
            Section {
                Toggle("Use Vocabulary Hints", isOn: $enabled)
                TextField("One name or term per line", text: $terms, axis: .vertical)
                    .lineLimit(5...10)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } footer: {
                Text("Add words you often dictate. When enabled, these terms go to the selected speech provider with each dictation.")
            }
        }
        .navigationTitle("Vocabulary Hints")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Save", action: save) }
        .onAppear {
            let vocabulary = settings.vocabulary
            enabled = vocabulary.enabled
            terms = vocabulary.terms.joined(separator: "\n")
        }
        .alert("Couldn’t save vocabulary", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func save() {
        do {
            try settings.saveVocabulary(enabled: enabled, text: terms)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct ProviderCredentialsView: View {
    let provider: SpeechProvider
    @Environment(\.scenePhase) private var scenePhase
    @State private var key = ""
    @State private var savedKey: String?
    @State private var showsKey = false
    @State private var showsConsent = false
    @State private var errorMessage = ""
    @State private var showsError = false
    private let settings = VoiceSettings()

    var body: some View {
        Form {
            Section {
                HStack {
                    APIKeyField(text: $key, isSecure: !showsKey)
                        .privacySensitive()
                    Button {
                        showsKey.toggle()
                    } label: {
                        Label(showsKey ? "Hide API Key" : "Show API Key",
                              systemImage: showsKey ? "eye.slash" : "eye")
                            .labelStyle(.iconOnly)
                            .frame(width: 44, height: 36)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("api-key-visibility")
                }
                Button("Save API Key") { showsConsent = true }
                    .accessibilityIdentifier("save-api-key")
                    .disabled(normalizedKey.isEmpty || normalizedKey == savedKey)
                if savedKey != nil {
                    Button("Remove API Key", role: .destructive, action: removeKey)
                }
            } header: {
                Text("Credentials")
            } footer: {
                Text("Use a key from your \(provider.title) account. EvenPhrase stores it in Keychain. \(provider.title) bills usage to your account.")
            }
        }
        .navigationTitle("\(provider.title) API Key")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: loadKey)
        .onDisappear(perform: clearKey)
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { showsKey = false }
            if phase == .background { clearKey() }
            if phase == .active, savedKey == nil, key.isEmpty { loadKey() }
        }
        .alert("Use \(provider.title) for dictation?", isPresented: $showsConsent) {
            Button("Allow and Save", action: saveKey)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("When you use this provider and tap Dictate, EvenPhrase sends microphone audio, language preferences, and any enabled vocabulary hints directly to \(provider.title).")
        }
        .alert("API Key", isPresented: $showsError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage)
        }
    }

    private var normalizedKey: String {
        key.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func loadKey() {
        do {
            savedKey = try settings.apiKey(for: provider)
            key = savedKey ?? ""
        } catch {
            show(error)
        }
    }

    private func saveKey() {
        let value = normalizedKey
        do {
            try settings.saveAPIKey(value, for: provider)
            savedKey = value
            key = value
            showsKey = false
        } catch {
            show(error)
        }
    }

    private func removeKey() {
        do {
            try settings.removeAPIKey(for: provider)
            clearKey()
        } catch {
            show(error)
        }
    }

    private func clearKey() {
        showsKey = false
        showsConsent = false
        key = ""
        savedKey = nil
    }

    private func show(_ error: Error) {
        errorMessage = error.localizedDescription
        showsError = true
    }
}

private struct APIKeyField: UIViewRepresentable {
    @Binding var text: String
    let isSecure: Bool

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.placeholder = "API key"
        field.accessibilityIdentifier = "provider-api-key"
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.isSecureTextEntry = isSecure
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.smartDashesType = .no
        field.smartQuotesType = .no
        field.clearButtonMode = .whileEditing
        field.addTarget(context.coordinator, action: #selector(Coordinator.textChanged(_:)), for: .editingChanged)
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.text = $text
        if field.isSecureTextEntry != isSecure {
            let selection = field.text == text ? field.selectedTextRange : nil
            field.isSecureTextEntry = isSecure
            field.text = text
            if let selection { field.selectedTextRange = selection }
        } else if field.text != text {
            field.text = text
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    @MainActor
    final class Coordinator: NSObject {
        var text: Binding<String>

        init(text: Binding<String>) {
            self.text = text
        }

        @objc func textChanged(_ sender: UITextField) {
            text.wrappedValue = sender.text ?? ""
        }
    }
}

private struct KeyboardSetupView: View {
    let provider: SpeechProvider

    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var permission = AVAudioApplication.shared.recordPermission
    @State private var keyStatus = "Checking…"
    private let settings = VoiceSettings()

    var body: some View {
        Form {
            Section("Microphone") {
                Text(permissionStatus)
                    .accessibilityIdentifier("microphone-permission")
                if permission == .undetermined {
                    Button("Allow Microphone Access") {
                        Task {
                            _ = await AVAudioApplication.requestRecordPermission()
                            refresh()
                        }
                    }
                    .accessibilityIdentifier("allow-microphone")
                } else if permission == .denied {
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                }
            }

            Section("Add the keyboard") {
                Text("In Settings, open General → Keyboard → Keyboards. Add EvenPhrase and turn on Allow Full Access.")
                Text("Full Access lets the keyboard connect directly to your chosen speech provider.")
                    .foregroundStyle(.secondary)
            }

            Section(provider.title) {
                NavigationLink(value: SettingsDestination.apiKey(provider)) {
                    LabeledContent("API Key", value: keyStatus)
                }
                .accessibilityIdentifier("setup-api-key")
            }

            Section("Dictate in another app") {
                Text("Select EvenPhrase with the globe key. Tap the mic to start, then tap Stop to insert the transcript.")
            }
        }
        .navigationTitle("Keyboard Setup")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: refresh)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refresh() }
        }
    }

    private var permissionStatus: String {
        switch permission {
        case .granted: "Microphone allowed"
        case .denied: "Microphone access is off"
        default: "Microphone permission required"
        }
    }

    private func refresh() {
        permission = AVAudioApplication.shared.recordPermission
        do {
            keyStatus = try settings.apiKey(for: provider) == nil ? "Required" : "Saved"
        } catch {
            keyStatus = "Unavailable"
        }
    }
}
