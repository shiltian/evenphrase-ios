import Foundation
import Security

struct VoiceSettings {
  static let group = "group.me.tianshilei.evenphrase"
  private let defaults: UserDefaults?

  init(defaults: UserDefaults? = UserDefaults(suiteName: VoiceSettings.group)) {
    self.defaults = defaults
  }

  enum StorageError: LocalizedError {
    case invalidKey
    case invalidVocabulary
    case invalidRecognitionContext
    case unavailable

    var errorDescription: String? {
      switch self {
      case .invalidKey: String(localized: "Enter an API key without spaces.")
      case .invalidVocabulary:
        String(
          localized: "Use up to 30 terms and 400 UTF-8 bytes total. Remove any angle brackets.")
      case .invalidRecognitionContext:
        String(localized: "Use a brief description of what you’ll dictate, up to 512 UTF-8 bytes.")
      case .unavailable: String(localized: "Couldn’t access EvenPhrase settings or Keychain.")
      }
    }
  }

  enum Feature: String, CaseIterable {
    case livePreview = "speech-live-preview"
    case autoCapitalization = "keyboard-auto-capitalization"
    case capsLock = "keyboard-caps-lock"
    case periodShortcut = "keyboard-period-shortcut"
    case characterPreview = "keyboard-character-preview"
    case keySounds = "keyboard-key-sounds"
    case keyHaptics = "keyboard-key-haptics"
    case audioLevel = "keyboard-audio-level"
    case dictationSounds = "dictation-sounds"
    case phoneMicrophone = "dictation-phone-microphone"

    var defaultValue: Bool {
      switch self {
      case .livePreview: false
      case .autoCapitalization, .capsLock, .periodShortcut, .characterPreview,
        .keySounds, .keyHaptics, .audioLevel, .dictationSounds, .phoneMicrophone:
        true
      }
    }
  }

  func isEnabled(_ feature: Feature) -> Bool {
    defaults?.object(forKey: preference(feature.rawValue)) as? Bool ?? feature.defaultValue
  }

  func setEnabled(_ enabled: Bool, for feature: Feature) throws {
    try setPreference(enabled, key: feature.rawValue)
  }

  enum ModelFeature: String, CaseIterable {
    case smartFormatting = "smart-formatting"
    case automaticPunctuation = "automatic-punctuation"
    case spokenPunctuation = "spoken-punctuation"
    case numerals
    case profanityFilter = "profanity-filter"
    case strictLanguageHints = "strict-language-hints"
  }

  func isEnabled(_ feature: ModelFeature, for model: SpeechModel) -> Bool {
    let key = modelKey(feature.rawValue, for: model)
    if let value = defaults?.object(forKey: preference(key)) as? Bool { return value }
    if feature == .smartFormatting, model.provider == .deepgram, model.id == "nova-3" {
      return defaults?.bool(forKey: preference("deepgram-smart-formatting")) ?? false
    }
    return feature == .automaticPunctuation
  }

  func setEnabled(_ enabled: Bool, for feature: ModelFeature, model: SpeechModel) throws {
    try setPreference(enabled, key: modelKey(feature.rawValue, for: model))
  }

  var speechSelection: SpeechSelection {
    let values =
      defaults?.dictionary(forKey: preference("speech-selection")) as? [String: String] ?? [:]
    let provider = values["provider"].flatMap(SpeechProvider.init(rawValue:))
    return SpeechSelection(provider: provider, modelID: values["model"])
  }

  func setSpeechSelection(_ selection: SpeechSelection) throws {
    if defaults?.stringArray(forKey: preference("speech-languages")) == nil {
      // Keep the previous selection's preferred languages when upgrading.
      try setPreference(preferredLanguageIDs, key: "speech-languages")
    }
    try setPreference(
      ["provider": selection.provider.rawValue, "model": selection.model.id],
      key: "speech-selection")
  }

  var preferredLanguages: [SpeechLanguage] {
    let ids = Set(preferredLanguageIDs)
    return SpeechLanguage.all.filter { ids.contains($0.id) }
  }

  func languages(for model: SpeechModel) -> [SpeechLanguage] {
    model.languageSelection(matching: preferredLanguageIDs)
  }

  private var preferredLanguageIDs: [String] {
    if let ids = defaults?.stringArray(forKey: preference("speech-languages")) {
      return ids
    }
    let model = speechSelection.model
    let legacyKey = "speech-languages.\(model.provider.rawValue).\(model.id)"
    if let ids = defaults?.stringArray(forKey: preference(legacyKey)) {
      return ids
    }
    switch defaults?.string(forKey: preference("speech-language")) {
    case "english": return ["en"]
    case "mandarin": return ["zh"]
    case "englishAndMandarin": return ["en", "zh"]
    default: return []
    }
  }

  @discardableResult
  func setLanguages(_ ids: Set<String>) throws -> [SpeechLanguage] {
    let selection = SpeechLanguage.all.filter { ids.contains($0.id) }
    try setPreference(selection.map(\.id), key: "speech-languages")
    return selection
  }

  @discardableResult
  func toggleLanguage(_ language: SpeechLanguage) throws -> [SpeechLanguage] {
    var ids = Set(preferredLanguageIDs)
    if !ids.insert(language.id).inserted { ids.remove(language.id) }
    return try setLanguages(ids)
  }

  struct Vocabulary {
    let enabled: Bool
    let terms: [String]
  }

  var vocabulary: Vocabulary {
    let values = defaults?.dictionary(forKey: preference("speech-vocabulary"))
    return Vocabulary(
      enabled: values?["enabled"] as? Bool ?? false, terms: values?["terms"] as? [String] ?? [])
  }

  func saveVocabulary(enabled: Bool, text: String) throws {
    var seen = Set<String>()
    let terms = text.split(whereSeparator: \.isNewline)
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty && seen.insert($0).inserted }
    guard terms.count <= 30, terms.reduce(0, { $0 + $1.utf8.count }) <= 400,
      terms.allSatisfy({ !$0.contains("<") && !$0.contains(">") })
    else {
      throw StorageError.invalidVocabulary
    }
    try setPreference(["enabled": enabled, "terms": terms], key: "speech-vocabulary")
  }

  func recognitionContext(for model: SpeechModel) -> String {
    guard model.settingsKind.supportsRecognitionContext else { return "" }
    return defaults?.string(forKey: preference(modelKey("recognition-context", for: model))) ?? ""
  }

  func saveRecognitionContext(_ context: String, for model: SpeechModel) throws {
    let context = context.trimmingCharacters(in: .whitespacesAndNewlines)
    guard context.utf8.count <= 512 else { throw StorageError.invalidRecognitionContext }
    try setPreference(context, key: modelKey("recognition-context", for: model))
  }

  func dictationOptions(for model: SpeechModel) -> DictationOptions {
    let vocabulary = vocabulary
    return DictationOptions(
      languageHints: languages(for: model).map(\.hintCode),
      vocabulary: vocabulary.enabled ? vocabulary.terms : [],
      recognitionContext: recognitionContext(for: model),
      livePreview: isEnabled(.livePreview),
      modelOptions: modelOptions(for: model)
    )
  }

  func openAITranscriptionDelay(for model: SpeechModel) -> OpenAITranscriptionDelay {
    let saved = defaults?.string(forKey: preference(modelKey("transcription-delay", for: model)))
    let legacy =
      model.provider == .openAI && model.id == "gpt-live-transcribe"
      ? defaults?.string(forKey: preference("openai-transcription-delay")) : nil
    return (saved ?? legacy).flatMap(OpenAITranscriptionDelay.init(rawValue:)) ?? .automatic
  }

  func setOpenAITranscriptionDelay(_ delay: OpenAITranscriptionDelay, for model: SpeechModel) throws
  {
    try setPreference(delay.rawValue, key: modelKey("transcription-delay", for: model))
  }

  func openAINoiseReduction(for model: SpeechModel) -> OpenAINoiseReduction {
    defaults?.string(forKey: preference(modelKey("noise-reduction", for: model)))
      .flatMap(OpenAINoiseReduction.init(rawValue:)) ?? .off
  }

  func setOpenAINoiseReduction(_ noiseReduction: OpenAINoiseReduction, for model: SpeechModel)
    throws
  {
    try setPreference(noiseReduction.rawValue, key: modelKey("noise-reduction", for: model))
  }

  func openAINoiseReductionStrength(for model: SpeechModel) -> Double {
    let key = modelKey("noise-reduction-strength", for: model)
    if let value = defaults?.object(forKey: preference(key)) as? Double,
      OpenAINoiseReduction.strengthRange.contains(value)
    {
      return value
    }
    return OpenAINoiseReduction.defaultStrength
  }

  func setOpenAINoiseReductionStrength(_ strength: Double, for model: SpeechModel) throws {
    try setPreference(strength, key: modelKey("noise-reduction-strength", for: model))
  }

  private func modelOptions(for model: SpeechModel) -> SpeechModelOptions {
    switch model.settingsKind {
    case .nova3:
      .nova3(
        DeepgramFormattingOptions(
          smartFormatting: isEnabled(.smartFormatting, for: model),
          automaticPunctuation: isEnabled(.automaticPunctuation, for: model),
          spokenPunctuation: isEnabled(.spokenPunctuation, for: model),
          numerals: isEnabled(.numerals, for: model),
          profanityFilter: isEnabled(.profanityFilter, for: model)
        ))
    case .scribeV3Live:
      .scribeV3Live
    case .sonioxV6:
      .sonioxV6(strictLanguageHints: isEnabled(.strictLanguageHints, for: model))
    case .gptLiveTranscribe:
      .gptLiveTranscribe(
        delay: openAITranscriptionDelay(for: model),
        noiseReduction: openAINoiseReduction(for: model),
        strength: openAINoiseReductionStrength(for: model)
      )
    }
  }

  func apiKey(for provider: SpeechProvider) throws -> String? {
    guard let defaults else { throw StorageError.unavailable }
    guard defaults.bool(forKey: consentKey(for: provider)) else { return nil }

    var query = keychainQuery(for: provider)
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var value: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &value)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess, let data = value as? Data,
      let key = String(data: data, encoding: .utf8)
    else { throw StorageError.unavailable }
    return key
  }

  func saveAPIKey(_ text: String, for provider: SpeechProvider) throws {
    guard let defaults else { throw StorageError.unavailable }
    let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !key.isEmpty, key.utf8.count <= 1_024,
      key.utf8.allSatisfy({ (33...126).contains($0) })
    else { throw StorageError.invalidKey }

    let query = keychainQuery(for: provider)
    let attributes = [kSecValueData as String: Data(key.utf8)]
    var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
    if status == errSecItemNotFound {
      var item = query.merging(attributes) { _, value in value }
      item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
      status = SecItemAdd(item as CFDictionary, nil)
    }
    guard status == errSecSuccess else { throw StorageError.unavailable }
    defaults.set(true, forKey: consentKey(for: provider))
  }

  func removeAPIKey(for provider: SpeechProvider) throws {
    guard let defaults else { throw StorageError.unavailable }
    let status = SecItemDelete(keychainQuery(for: provider) as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw StorageError.unavailable
    }
    defaults.removeObject(forKey: consentKey(for: provider))
  }

  private func consentKey(for provider: SpeechProvider) -> String {
    preference("\(provider.rawValue)-consent")
  }

  private func modelKey(_ field: String, for model: SpeechModel) -> String {
    "speech-model.\(model.provider.rawValue).\(model.id).\(field)"
  }

  private func setPreference(_ value: Any, key: String) throws {
    guard let defaults else { throw StorageError.unavailable }
    defaults.set(value, forKey: preference(key))
  }

  private func keychainQuery(for provider: SpeechProvider) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrAccessGroup as String: Self.group,
      kSecAttrService as String: "me.tianshilei.evenphrase.\(provider.rawValue)",
      kSecAttrAccount as String: preference("api-key"),
    ]
  }

  private func preference(_ key: String) -> String {
    if usesSimulatedSpeech { return "simulator-test.\(key)" }
    return key
  }

  var usesSimulatedSpeech: Bool {
    #if DEBUG && targetEnvironment(simulator)
      defaults?.bool(forKey: Self.simulatorModeKey) == true
    #else
      false
    #endif
  }

  #if DEBUG && targetEnvironment(simulator)
    private static let simulatorModeKey = "simulator-test.enabled"

    static func configureSimulatorTestMode() {
      let defaults = UserDefaults(suiteName: group)
      if ProcessInfo.processInfo.arguments.contains("--simulate-speech") {
        defaults?.set(true, forKey: simulatorModeKey)
      } else {
        defaults?.removeObject(forKey: simulatorModeKey)
      }
    }
  #endif
}
