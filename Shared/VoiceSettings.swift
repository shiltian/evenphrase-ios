import Foundation
import Security

struct VoiceSettings {
    static let group = "group.me.tianshilei.evenphrase"
    private let defaults = UserDefaults(suiteName: Self.group)

    enum StorageError: LocalizedError {
        case invalidKey
        case invalidVocabulary
        case unavailable

        var errorDescription: String? {
            switch self {
            case .invalidKey: "Enter an API key without spaces."
            case .invalidVocabulary: "Use up to 30 terms and 400 UTF-8 bytes total. Remove any angle brackets."
            case .unavailable: "Couldn’t access EvenPhrase settings or Keychain."
            }
        }
    }

    enum Feature: String, CaseIterable {
        case livePreview = "speech-live-preview"
        case smartFormatting = "deepgram-smart-formatting"
        case autoCapitalization = "keyboard-auto-capitalization"
        case capsLock = "keyboard-caps-lock"
        case periodShortcut = "keyboard-period-shortcut"
        case characterPreview = "keyboard-character-preview"
        case keySounds = "keyboard-key-sounds"
        case keyHaptics = "keyboard-key-haptics"
        case audioLevel = "keyboard-audio-level"

        var defaultValue: Bool {
            switch self {
            case .livePreview, .smartFormatting: false
            case .autoCapitalization, .capsLock, .periodShortcut, .characterPreview,
                 .keySounds, .keyHaptics, .audioLevel: true
            }
        }
    }

    func isEnabled(_ feature: Feature) -> Bool {
        defaults?.object(forKey: preference(feature.rawValue)) as? Bool ?? feature.defaultValue
    }

    func setEnabled(_ enabled: Bool, for feature: Feature) throws {
        try setPreference(enabled, key: feature.rawValue)
    }

    var speechSelection: SpeechSelection {
        let values = defaults?.dictionary(forKey: preference("speech-selection")) as? [String: String] ?? [:]
        let provider = values["provider"].flatMap(SpeechProvider.init(rawValue:))
        return SpeechSelection(provider: provider, modelID: values["model"])
    }

    func setSpeechSelection(_ selection: SpeechSelection) throws {
        try setPreference(["provider": selection.provider.rawValue, "model": selection.model.id], key: "speech-selection")
    }

    func languages(for model: SpeechModel) -> [SpeechLanguage] {
        if let ids = defaults?.stringArray(forKey: preference(languageKey(for: model))) {
            return model.languageSelection(matching: ids)
        }
        // Older builds used one language preset across providers.
        let legacyIDs: [String]
        switch defaults?.string(forKey: preference("speech-language")) {
        case "english": legacyIDs = ["en"]
        case "mandarin": legacyIDs = ["zh"]
        case "englishAndMandarin": legacyIDs = ["en", "zh"]
        default: legacyIDs = []
        }
        return model.languageSelection(matching: legacyIDs)
    }

    @discardableResult
    func setLanguages(_ ids: [String], for model: SpeechModel) throws -> [SpeechLanguage] {
        let selection = model.languageSelection(matching: ids)
        try setPreference(selection.map(\.id), key: languageKey(for: model))
        return selection
    }

    @discardableResult
    func toggleLanguage(_ language: SpeechLanguage, for model: SpeechModel) throws -> [SpeechLanguage] {
        let current = languages(for: model)
        var ids = current.map(\.id)
        if let index = ids.firstIndex(of: language.id) {
            guard ids.count > 1 || model.supportsAutoDetect else { return current }
            ids.remove(at: index)
        } else {
            ids.append(language.id)
        }
        return try setLanguages(ids, for: model)
    }

    struct Vocabulary {
        let enabled: Bool
        let terms: [String]
    }

    var vocabulary: Vocabulary {
        let values = defaults?.dictionary(forKey: preference("speech-vocabulary"))
        return Vocabulary(enabled: values?["enabled"] as? Bool ?? false, terms: values?["terms"] as? [String] ?? [])
    }

    func saveVocabulary(enabled: Bool, text: String) throws {
        var seen = Set<String>()
        let terms = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
        guard terms.count <= 30, terms.reduce(0, { $0 + $1.utf8.count }) <= 400,
              terms.allSatisfy({ !$0.contains("<") && !$0.contains(">") }) else {
            throw StorageError.invalidVocabulary
        }
        try setPreference(["enabled": enabled, "terms": terms], key: "speech-vocabulary")
    }

    func dictationOptions(for model: SpeechModel) -> DictationOptions {
        let vocabulary = vocabulary
        return DictationOptions(
            languageHints: languages(for: model).map(\.hintCode),
            vocabulary: vocabulary.enabled ? vocabulary.terms : [],
            livePreview: isEnabled(.livePreview)
        )
    }

    var openAITranscriptionDelay: OpenAITranscriptionDelay {
        defaults?.string(forKey: preference("openai-transcription-delay"))
            .flatMap(OpenAITranscriptionDelay.init(rawValue:)) ?? .automatic
    }

    func setOpenAITranscriptionDelay(_ delay: OpenAITranscriptionDelay) throws {
        try setPreference(delay.rawValue, key: "openai-transcription-delay")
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
              let key = String(data: data, encoding: .utf8) else { throw StorageError.unavailable }
        return key
    }

    func saveAPIKey(_ text: String, for provider: SpeechProvider) throws {
        guard let defaults else { throw StorageError.unavailable }
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, key.utf8.count <= 1_024,
              key.utf8.allSatisfy({ (33...126).contains($0) }) else { throw StorageError.invalidKey }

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
        guard status == errSecSuccess || status == errSecItemNotFound else { throw StorageError.unavailable }
        defaults.removeObject(forKey: consentKey(for: provider))
    }

    private func consentKey(for provider: SpeechProvider) -> String {
        preference("\(provider.rawValue)-consent")
    }

    private func languageKey(for model: SpeechModel) -> String {
        "speech-languages.\(model.provider.rawValue).\(model.id)"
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
            kSecAttrAccount as String: preference("api-key")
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
