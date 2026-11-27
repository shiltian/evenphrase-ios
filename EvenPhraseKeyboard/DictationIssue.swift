enum DictationIssue: Error, Equatable {
    case fullAccess
    case missingKey(SpeechProvider)
    case rejectedKey(SpeechProvider)
    case keyUnavailable
    case microphonePermission
    case microphoneInterrupted
    case billing(SpeechProvider)
    case message(String)

    var message: String {
        switch self {
        case .fullAccess: "Allow Full Access in Settings"
        case .missingKey: "Add the provider’s API key in EvenPhrase"
        case .rejectedKey(let provider): "Check the \(provider.title) API key"
        case .keyUnavailable: "Can’t read the API key. Tap to retry."
        case .microphonePermission: "Allow microphone access in Settings"
        case .microphoneInterrupted: "Mic interrupted. Tap to retry."
        case .billing(let provider): "Check \(provider.title) billing or usage budget"
        case .message(let text): text
        }
    }

    var settingsDestination: SettingsDestination? {
        switch self {
        case .fullAccess, .microphonePermission: .keyboardSetup
        case .missingKey(let provider), .rejectedKey(let provider): .apiKey(provider)
        default: nil
        }
    }
}
