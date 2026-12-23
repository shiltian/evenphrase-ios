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
    shouldAllowExtensionPointIdentifier extensionPointIdentifier: UIApplication
      .ExtensionPointIdentifier
  ) -> Bool {
    extensionPointIdentifier != .keyboard
  }
}

private enum SettingsPage: Hashable {
  case keyboardSetup, speechModel, modelSettings, speechLanguages, vocabularyHints
  case keyboardPreferences
  case apiKey(SpeechProvider)

  init(_ destination: SettingsDestination) {
    switch destination {
    case .keyboardSetup: self = .keyboardSetup
    case .apiKey(let provider): self = .apiKey(provider)
    }
  }
}

private enum APIKeyStatus {
  case checking, required, saved, unavailable

  var title: LocalizedStringResource {
    switch self {
    case .checking: LocalizedStringResource("Checking…", comment: "API key status while loading.")
    case .required: LocalizedStringResource("Required", comment: "API key status when missing.")
    case .saved: LocalizedStringResource("Saved", comment: "API key status when stored.")
    case .unavailable:
      LocalizedStringResource("Unavailable", comment: "API key status when inaccessible.")
    }
  }

  init(for provider: SpeechProvider, settings: VoiceSettings) {
    do {
      self = try settings.apiKey(for: provider) == nil ? .required : .saved
    } catch {
      self = .unavailable
    }
  }
}

private struct SettingsView: View {
  @Environment(\.scenePhase) private var scenePhase
  @State private var selection = SpeechSelection()
  @State private var speechLanguages: [SpeechLanguage] = []
  @State private var features: [VoiceSettings.Feature: Bool] = [:]
  @State private var microphonePermission = AVAudioApplication.shared.recordPermission
  @State private var keyStatus = APIKeyStatus.checking
  @State private var settingsError = false
  @State private var path: [SettingsPage] = []
  private let settings = VoiceSettings()

  var body: some View {
    NavigationStack(path: $path) {
      Form {
        Section {
          NavigationLink(value: SettingsPage.keyboardSetup) {
            if microphonePermission == .granted {
              SettingsLabel("Keyboard Setup", symbol: "checklist", color: .blue)
            } else {
              SettingsLabel("Allow Microphone", symbol: "mic.fill", color: .red)
            }
          }
          .accessibilityIdentifier("keyboard-setup")
        }

        Section("Speech Recognition") {
          NavigationLink(value: SettingsPage.speechModel) {
            LabeledContent {
              VStack(alignment: .trailing, spacing: 2) {
                Text(selection.model.title)
                Text(selection.provider.title)
                  .font(.subheadline)
              }
              .multilineTextAlignment(.trailing)
            } label: {
              SettingsLabel("Speech Model", symbol: "waveform.and.mic", color: .indigo)
            }
          }
          .accessibilityIdentifier("speech-model")

          NavigationLink(value: SettingsPage.apiKey(selection.provider)) {
            LabeledContent {
              Text(keyStatus.title)
            } label: {
              SettingsLabel("API Key", symbol: "key.fill", color: .gray)
            }
          }
          .accessibilityIdentifier("speech-credentials")

          NavigationLink(value: SettingsPage.modelSettings) {
            SettingsLabel("Model Settings", symbol: "slider.horizontal.3", color: .teal)
          }
          .accessibilityIdentifier("model-settings")
        }

        Section {
          NavigationLink(value: SettingsPage.speechLanguages) {
            LabeledContent {
              Text(speechLanguages.summary)
            } label: {
              SettingsLabel("Speech Languages", symbol: "globe", color: .blue)
            }
          }
          .accessibilityIdentifier("speech-languages")

          NavigationLink(value: SettingsPage.vocabularyHints) {
            SettingsLabel("Vocabulary Hints", symbol: "character.book.closed.fill", color: .orange)
          }

          Toggle(isOn: enabled(.livePreview)) {
            SettingsLabel("Live Preview", symbol: "captions.bubble.fill", color: .green)
          }
          .accessibilityIdentifier("speech-live-preview")
          Toggle(isOn: enabled(.audioLevel)) {
            SettingsLabel("Show Audio Level", symbol: "waveform", color: .pink)
          }
          .accessibilityIdentifier("keyboard-audio-level")
          Toggle(isOn: enabled(.dictationSounds)) {
            SettingsLabel("Dictation Sounds", symbol: "speaker.wave.2.fill", color: .purple)
          }
          .accessibilityIdentifier("dictation-sounds")
          Toggle(isOn: enabled(.phoneMicrophone)) {
            SettingsLabel("Use iPhone Microphone", symbol: "mic.fill", color: .red)
          }
          .accessibilityIdentifier("dictation-phone-microphone")
        } header: {
          Text("Dictation")
        } footer: {
          Text(
            "With Bluetooth headphones, EvenPhrase records through the iPhone so the headphones keep playing in high quality. Turn this off to use the headphones’ microphone."
          )
        }

        Section {
          NavigationLink(value: SettingsPage.keyboardPreferences) {
            SettingsLabel("Keyboard", symbol: "keyboard.fill", color: .gray)
          }
          .accessibilityIdentifier("keyboard-preferences")
        } footer: {
          AppInfoFooter()
        }
      }
      .navigationTitle(Text(verbatim: "EvenPhrase"))
      .navigationDestination(for: SettingsPage.self) { page in
        switch page {
        case .keyboardSetup: KeyboardSetupView(provider: selection.provider)
        case .speechModel: SpeechModelPickerView(selection: selection, select: updateSelection)
        case .modelSettings: ModelSettingsView(model: selection.model)
        case .speechLanguages:
          SpeechLanguagesView(model: selection.model, selection: $speechLanguages)
        case .vocabularyHints: VocabularyHintsView(provider: selection.provider)
        case .keyboardPreferences: KeyboardPreferencesView(enabled: enabled)
        case .apiKey(let provider): ProviderCredentialsView(provider: provider)
        }
      }
      .onAppear(perform: reloadConfiguration)
    }
    .onOpenURL { url in
      reloadConfiguration()
      if let destination = SettingsDestination(url: url) {
        path = [SettingsPage(destination)]
      } else if url == SettingsDestination.homeURL {
        path.removeAll()
      }
    }
    .onChange(of: scenePhase) { _, phase in
      if phase == .active { reloadConfiguration() }
    }
    .alert("Couldn’t save settings", isPresented: $settingsError) {
      Button("OK", role: .cancel) {}
    }
  }

  private func enabled(_ feature: VoiceSettings.Feature) -> Binding<Bool> {
    Binding(
      get: { features[feature] ?? settings.isEnabled(feature) },
      set: { enabled in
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
    speechLanguages = settings.preferredLanguages
    features = Dictionary(
      uniqueKeysWithValues: VoiceSettings.Feature.allCases.map { ($0, settings.isEnabled($0)) })
    microphonePermission = AVAudioApplication.shared.recordPermission
    keyStatus = APIKeyStatus(for: selection.provider, settings: settings)
  }

  private func updateSelection(_ selection: SpeechSelection) -> Bool {
    guard self.selection != selection else { return true }
    do {
      try settings.setSpeechSelection(selection)
      self.selection = selection
      keyStatus = APIKeyStatus(for: selection.provider, settings: settings)
      return true
    } catch {
      settingsError = true
      return false
    }
  }
}

// A row title with a colored symbol tile, as in the Settings app.
private struct SettingsLabel: View {
  let title: LocalizedStringResource
  let symbol: String
  let color: Color

  init(_ title: LocalizedStringResource, symbol: String, color: Color) {
    self.title = title
    self.symbol = symbol
    self.color = color
  }

  var body: some View {
    Label {
      Text(title)
    } icon: {
      SettingsIcon(symbol: symbol, color: color)
    }
  }
}

private struct SettingsIcon: View {
  let symbol: String
  let color: Color
  @ScaledMetric(relativeTo: .body) private var size: CGFloat = 30

  var body: some View {
    Image(systemName: symbol)
      .font(.system(size: size * 0.53, weight: .semibold))
      .foregroundStyle(.white)
      .frame(width: size, height: size)
      .background(color.gradient, in: .rect(cornerRadius: size * 0.26, style: .continuous))
      .accessibilityHidden(true)
  }
}

private struct KeyboardPreferencesView: View {
  let enabled: (VoiceSettings.Feature) -> Binding<Bool>

  var body: some View {
    Form {
      Section("Typing") {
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
      }

      Section("Feedback") {
        Toggle("Key Sounds", isOn: enabled(.keySounds))
          .accessibilityIdentifier("keyboard-key-sounds")
        Toggle("Tap Haptics", isOn: enabled(.keyHaptics))
          .accessibilityIdentifier("keyboard-key-haptics")
      }
    }
    .navigationTitle("Keyboard")
    .navigationBarTitleDisplayMode(.inline)
  }
}

private struct AppInfoFooter: View {
  private static let privacyPolicyURL =
    URL(string: "https://github.com/shiltian/evenphrase-ios/blob/main/PRIVACY.md")!

  var body: some View {
    let bundle = Bundle.main
    VStack(spacing: 4) {
      Link(destination: Self.privacyPolicyURL) {
        Text("Privacy Policy")
          .foregroundStyle(Color.accentColor)
          .frame(minHeight: 44)
          .contentShape(Rectangle())
      }
      if let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
      {
        if let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
          Text("Version \(version) (\(build))")
        } else {
          Text("Version \(version)")
        }
      }
      if let copyright = bundle.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String
      {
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
            Label {
              if showsKey {
                Text("Hide API Key")
              } else {
                Text("Show API Key")
              }
            } icon: {
              Image(systemName: showsKey ? "eye.slash" : "eye")
            }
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
        VStack(alignment: .leading, spacing: 6) {
          Text(
            "Use a key from your \(provider.title) account. EvenPhrase stores it in Keychain. \(provider.title) bills usage to your account."
          )
          if provider == .elevenLabs {
            Text("ElevenLabs charges extra when vocabulary hints are used.")
          }
        }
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
      Text(
        "When you use this provider and tap Dictate, EvenPhrase sends microphone audio, language preferences, and any configured vocabulary and context directly to \(provider.title)."
      )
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
    field.placeholder = String(
      localized: "API key", comment: "Placeholder in the credential field.")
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
    field.addTarget(
      context.coordinator, action: #selector(Coordinator.textChanged(_:)), for: .editingChanged)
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
  @State private var keyStatus = APIKeyStatus.checking
  private let settings = VoiceSettings()

  var body: some View {
    Form {
      Section("Microphone") {
        HStack {
          Label {
            Text(permissionStatus)
              .accessibilityIdentifier("microphone-permission")
          } icon: {
            SettingsIcon(symbol: "mic.fill", color: .red)
          }
          Spacer()
          if permission == .granted {
            Image(systemName: "checkmark.circle.fill")
              .foregroundStyle(.green)
              .accessibilityHidden(true)
          }
        }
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

      Section {
        SetupStep(1, "Open Settings → General → Keyboard → Keyboards.")
        SetupStep(2, "Tap Add New Keyboard, then choose EvenPhrase.")
        SetupStep(3, "Tap EvenPhrase and turn on Allow Full Access.")
      } header: {
        Text("Add the keyboard")
      } footer: {
        Text("Full Access lets the keyboard connect directly to your chosen speech provider.")
      }

      Section(provider.title) {
        NavigationLink(value: SettingsPage.apiKey(provider)) {
          LabeledContent {
            Text(keyStatus.title)
          } label: {
            SettingsLabel("API Key", symbol: "key.fill", color: .gray)
          }
        }
        .accessibilityIdentifier("setup-api-key")
      }

      Section("Dictate in another app") {
        SetupStep(1, "In any app, tap a text field and switch to EvenPhrase with the globe key.")
        SetupStep(2, "Tap the mic and speak, then tap Stop to insert your words.")
      }
    }
    .navigationTitle("Keyboard Setup")
    .navigationBarTitleDisplayMode(.inline)
    .onAppear(perform: refresh)
    .onChange(of: scenePhase) { _, phase in
      if phase == .active { refresh() }
    }
  }

  private var permissionStatus: LocalizedStringResource {
    switch permission {
    case .granted: "Microphone allowed"
    case .denied: "Microphone access is off"
    default: "Microphone permission required"
    }
  }

  private func refresh() {
    permission = AVAudioApplication.shared.recordPermission
    keyStatus = APIKeyStatus(for: provider, settings: settings)
  }
}

private struct SetupStep: View {
  let number: Int
  let text: LocalizedStringResource

  init(_ number: Int, _ text: LocalizedStringResource) {
    self.number = number
    self.text = text
  }

  var body: some View {
    Label {
      Text(text)
    } icon: {
      Image(systemName: "\(number).circle.fill")
        .font(.title2)
        .foregroundStyle(.tint)
        .accessibilityHidden(true)
    }
  }
}
