import SwiftUI

struct SpeechModelPickerView: View {
  let selection: SpeechSelection
  let select: (SpeechSelection) -> Bool
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    List {
      ForEach(SpeechProvider.alphabetical) { provider in
        Section(provider.title) {
          ForEach(provider.models) { model in
            let selected = model == selection.model
            Button {
              if select(SpeechSelection(provider: provider, modelID: model.id)) {
                dismiss()
              }
            } label: {
              HStack {
                Text(model.title)
                Spacer()
                if selected {
                  Image(systemName: "checkmark")
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                }
              }
              .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
          }
        }
      }
    }
    .navigationTitle("Speech Model")
    .navigationBarTitleDisplayMode(.inline)
  }
}

struct ModelSettingsView: View {
  let model: SpeechModel

  @Environment(\.scenePhase) private var scenePhase
  @State private var hasLanguageHints = false
  @State private var features: [VoiceSettings.ModelFeature: Bool] = [:]
  @State private var delay = OpenAITranscriptionDelay.automatic
  @State private var noiseReduction = OpenAINoiseReduction.automatic
  @State private var noiseReductionStrength = OpenAINoiseReduction.defaultStrength
  @State private var settingsError = false
  private let settings = VoiceSettings()

  var body: some View {
    Form {
      if model.settingsKind.supportsRecognitionContext {
        Section("Recognition") {
          NavigationLink("Recognition Context") { RecognitionContextView(model: model) }
            .accessibilityIdentifier("model-recognition-context")
        }
      }

      switch model.settingsKind {
      case .nova3:
        deepgramOptions
      case .scribeV3Live:
        EmptyView()
      case .sonioxV6:
        sonioxOptions
      case .gptLiveTranscribe:
        openAIOptions
      }
    }
    .navigationTitle(model.title)
    .navigationBarTitleDisplayMode(.inline)
    .onAppear(perform: reload)
    .onChange(of: scenePhase) { _, phase in
      if phase == .active { reload() }
    }
    .alert("Couldn’t save model settings", isPresented: $settingsError) {
      Button("OK", role: .cancel) {}
    }
  }

  private var deepgramOptions: some View {
    let smartFormatting = value(.smartFormatting)
    let punctuationEnabled = smartFormatting || value(.automaticPunctuation)

    return Section {
      Toggle("Smart Formatting", isOn: enabled(.smartFormatting))
        .accessibilityIdentifier("model-smart-formatting")
      Toggle(
        "Automatic Punctuation",
        isOn: smartFormatting ? .constant(true) : enabled(.automaticPunctuation)
      )
      .disabled(smartFormatting)
      .accessibilityIdentifier("model-automatic-punctuation")
      Toggle(
        "Spoken Punctuation",
        isOn: punctuationEnabled ? enabled(.spokenPunctuation) : .constant(false)
      )
      .disabled(!punctuationEnabled)
      .accessibilityIdentifier("model-spoken-punctuation")
      Toggle("Numerals", isOn: smartFormatting ? .constant(true) : enabled(.numerals))
        .disabled(smartFormatting)
        .accessibilityIdentifier("model-numerals")
      Toggle("Profanity Filter", isOn: enabled(.profanityFilter))
        .accessibilityIdentifier("model-profanity-filter")
    } header: {
      Text("Transcript Formatting")
    } footer: {
      Text(
        "Automatic Punctuation also adds capitalization. Smart Formatting includes both and formats numbers and dates where supported. Spoken Punctuation interprets English commands like “comma”."
      )
    }
  }

  private var sonioxOptions: some View {
    Section {
      Toggle(
        "Strict Language Hints",
        isOn: hasLanguageHints ? enabled(.strictLanguageHints) : .constant(false)
      )
      .disabled(!hasLanguageHints)
      .accessibilityIdentifier("model-strict-language-hints")
    } footer: {
      if hasLanguageHints {
        Text("Soniox strongly favors your preferred languages when strict hints are on.")
      } else {
        Text("Choose a language supported by Soniox in Speech Languages to enable strict hints.")
      }
    }
  }

  private var openAIOptions: some View {
    Group {
      Section {
        Picker(
          "Transcription Delay",
          selection: persisted($delay) {
            try settings.setOpenAITranscriptionDelay($0, for: model)
          }
        ) {
          ForEach(OpenAITranscriptionDelay.allCases) { delay in
            Text(delay.title).tag(delay)
          }
        }
        .accessibilityIdentifier("model-transcription-delay")
      } footer: {
        Text("Higher delays give OpenAI more audio context before it returns text.")
      }

      Section {
        Picker(
          "Noise Reduction",
          selection: persisted($noiseReduction) {
            try settings.setOpenAINoiseReduction($0, for: model)
          }
        ) {
          ForEach(OpenAINoiseReduction.allCases) { mode in
            Text(mode.title).tag(mode)
          }
        }
        .accessibilityIdentifier("model-noise-reduction")
        if noiseReduction == .nearField || noiseReduction == .farField {
          LabeledContent(
            "Suppression Strength", value: noiseReductionStrength.formatted(.percent)
          )
          .accessibilityHidden(true)
          Slider(
            value: persisted($noiseReductionStrength) {
              try settings.setOpenAINoiseReductionStrength($0, for: model)
            },
            in: OpenAINoiseReduction.strengthRange, step: 0.05
          ) {
            Text("Suppression Strength")
          }
          .accessibilityIdentifier("model-noise-reduction-strength")
        }
      } footer: {
        Text("Near Field suits close microphones. Far Field suits room audio.")
      }
    }
  }

  private func value(_ feature: VoiceSettings.ModelFeature) -> Bool {
    features[feature] ?? settings.isEnabled(feature, for: model)
  }

  private func enabled(_ feature: VoiceSettings.ModelFeature) -> Binding<Bool> {
    persisted(
      Binding(get: { value(feature) }, set: { features[feature] = $0 })
    ) { value in
      try settings.setEnabled(value, for: feature, model: model)
    }
  }

  private func persisted<Value>(
    _ selection: Binding<Value>, save: @escaping (Value) throws -> Void
  ) -> Binding<Value> {
    Binding(
      get: { selection.wrappedValue },
      set: { value in
        do {
          try save(value)
          selection.wrappedValue = value
        } catch {
          settingsError = true
        }
      })
  }

  private func reload() {
    hasLanguageHints = !settings.languages(for: model).isEmpty
    features = Dictionary(
      uniqueKeysWithValues: VoiceSettings.ModelFeature.allCases.map {
        ($0, settings.isEnabled($0, for: model))
      })
    if model.settingsKind == .gptLiveTranscribe {
      delay = settings.openAITranscriptionDelay(for: model)
      noiseReduction = settings.openAINoiseReduction(for: model)
      noiseReductionStrength = settings.openAINoiseReductionStrength(for: model)
    }
  }
}

struct SpeechLanguagesView: View {
  let model: SpeechModel
  @Binding var selection: [SpeechLanguage]
  @State private var search = ""
  @State private var settingsError = false
  private let settings = VoiceSettings()

  var body: some View {
    let supportedIDs = Set(model.languages.map(\.id))
    let supported = matchingLanguages.filter { supportedIDs.contains($0.id) }
    let other = matchingLanguages.filter { !supportedIDs.contains($0.id) }

    List {
      if search.isEmpty {
        Section {
          row(Text("Auto-detect"), selected: selection.isEmpty) { changeLanguage(nil) }
            .accessibilityIdentifier("language-auto")
        } footer: {
          Text("The model detects languages from your speech when no hints apply.")
        }
      }

      if !supported.isEmpty {
        Section {
          ForEach(supported, content: languageRow)
        } header: {
          Text("Supported by \(model.title)")
        } footer: {
          Text("Your choices apply across models. Each model uses the languages it supports.")
        }
      }

      if !other.isEmpty {
        Section("Supported by Other Models") {
          ForEach(other, content: languageRow)
        }
      }
    }
    .searchable(
      text: $search, placement: .navigationBarDrawer(displayMode: .always),
      prompt: "Search languages"
    )
    .navigationTitle("Speech Languages")
    .navigationBarTitleDisplayMode(.inline)
    .alert("Couldn’t save languages", isPresented: $settingsError) {
      Button("OK", role: .cancel) {}
    }
  }

  private var matchingLanguages: [SpeechLanguage] {
    guard !search.isEmpty else { return SpeechLanguage.all }
    return SpeechLanguage.all.filter { $0.title.localizedStandardContains(search) }
  }

  private func languageRow(_ language: SpeechLanguage) -> some View {
    let selected = selection.contains { $0.id == language.id }
    return row(Text(language.title), flag: language.flag, selected: selected) {
      changeLanguage(language)
    }
    .accessibilityIdentifier("language-\(language.id)")
  }

  private func row(
    _ title: Text, flag: String? = nil, selected: Bool, action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      HStack {
        if let flag {
          Text(flag)
            .accessibilityHidden(true)
        }
        title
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
        selection = try settings.toggleLanguage(language)
      } else {
        selection = try settings.setLanguages([])
      }
    } catch {
      settingsError = true
    }
  }
}

struct VocabularyHintsView: View {
  let provider: SpeechProvider

  @State private var enabled = false
  @State private var terms = ""
  @State private var errorMessage: String?
  private let settings = VoiceSettings()

  var body: some View {
    Form {
      Section {
        Toggle("Use Vocabulary Hints", isOn: saving($enabled))
          .accessibilityIdentifier("vocabulary-enabled")
        TextField("One name or term per line", text: saving($terms), axis: .vertical)
          .lineLimit(5...10)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .accessibilityIdentifier("vocabulary-terms")
      } footer: {
        VStack(alignment: .leading, spacing: 6) {
          SettingsErrorText(message: errorMessage)
          Text(
            "Add words you often dictate. When enabled, these terms go to your selected provider with each dictation."
          )
          if provider == .elevenLabs {
            Text("ElevenLabs charges extra when vocabulary hints are used.")
          }
        }
      }
    }
    .navigationTitle("Vocabulary Hints")
    .navigationBarTitleDisplayMode(.inline)
    .onAppear {
      let vocabulary = settings.vocabulary
      enabled = vocabulary.enabled
      terms = vocabulary.terms.joined(separator: "\n")
    }
  }

  // Save each valid edit so leaving the page keeps it. Invalid text stays unsaved and explained.
  private func saving<Value>(_ value: Binding<Value>) -> Binding<Value> {
    Binding(
      get: { value.wrappedValue },
      set: {
        value.wrappedValue = $0
        save()
      })
  }

  private func save() {
    do {
      try settings.saveVocabulary(enabled: enabled, text: terms)
      errorMessage = nil
    } catch {
      errorMessage = error.localizedDescription
    }
  }
}

private struct RecognitionContextView: View {
  let model: SpeechModel

  @State private var context = ""
  @State private var errorMessage: String?
  private let settings = VoiceSettings()

  var body: some View {
    Form {
      Section {
        TextField("Topic or setting", text: savedContext, axis: .vertical)
          .lineLimit(2...5)
          .accessibilityIdentifier("recognition-context")
      } footer: {
        VStack(alignment: .leading, spacing: 6) {
          SettingsErrorText(message: errorMessage)
          Text(
            "A short description of what you’ll dictate can help \(model.provider.title) recognize your words. It is sent with each dictation."
          )
        }
      }
    }
    .navigationTitle("Recognition Context")
    .navigationBarTitleDisplayMode(.inline)
    .onAppear { context = settings.recognitionContext(for: model) }
  }

  // Save each valid edit so leaving the page keeps it. Invalid text stays unsaved and explained.
  private var savedContext: Binding<String> {
    Binding(
      get: { context },
      set: {
        context = $0
        save()
      })
  }

  private func save() {
    do {
      try settings.saveRecognitionContext(context, for: model)
      errorMessage = nil
    } catch {
      errorMessage = error.localizedDescription
    }
  }
}

private struct SettingsErrorText: View {
  let message: String?

  var body: some View {
    if let message {
      Text(message)
        .foregroundStyle(.red)
        .accessibilityIdentifier("settings-error")
    }
  }
}
