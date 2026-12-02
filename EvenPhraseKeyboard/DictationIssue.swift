import Foundation

enum DictationIssue: Error, Equatable {
  case fullAccess
  case missingKey(SpeechProvider)
  case rejectedKey(SpeechProvider)
  case keyUnavailable
  case microphonePermission
  case microphoneUnavailable
  case microphoneDidNotStart
  case microphoneInterrupted
  case microphoneDidNotStop
  case unsupportedMicrophoneFormat
  case transcriptionTimeout
  case noSpeech
  case dictationDiscarded
  case connectionTooSlow
  case billing(SpeechProvider)
  case usageLimit(SpeechProvider)
  case transcriptionFailed(SpeechProvider)
  case disconnected(SpeechProvider)
  case elevenLabsTermsNotAccepted
  case languageSaveFailed

  var message: String {
    switch self {
    case .fullAccess: String(localized: "Allow Full Access in Settings")
    case .missingKey: String(localized: "Add the provider’s API key in EvenPhrase")
    case .rejectedKey(let provider): String(localized: "Check the \(provider.title) API key")
    case .keyUnavailable: String(localized: "Can’t read the API key. Tap to retry.")
    case .microphonePermission: String(localized: "Allow microphone access in Settings")
    case .microphoneUnavailable: String(localized: "Microphone unavailable. Tap to retry.")
    case .microphoneDidNotStart: String(localized: "Microphone did not start. Tap to retry.")
    case .microphoneInterrupted: String(localized: "Mic interrupted. Tap to retry.")
    case .microphoneDidNotStop: String(localized: "Microphone did not stop. Tap to retry.")
    case .unsupportedMicrophoneFormat: String(localized: "Unsupported microphone format")
    case .transcriptionTimeout: String(localized: "Transcription timed out. Tap to retry.")
    case .noSpeech: String(localized: "No speech recognized")
    case .dictationDiscarded:
      String(
        localized: "Dictation discarded",
        comment: "Typing, editing, or changing fields canceled a dictation before insertion.")
    case .connectionTooSlow: String(localized: "Connection too slow. Tap to retry.")
    case .billing(let provider):
      String(localized: "Check \(provider.title) billing or usage budget")
    case .usageLimit(let provider): String(localized: "\(provider.title) usage limit reached")
    case .transcriptionFailed(let provider):
      String(localized: "\(provider.title) couldn’t transcribe this audio")
    case .disconnected(let provider):
      String(localized: "\(provider.title) disconnected. Tap to retry.")
    case .elevenLabsTermsNotAccepted:
      String(localized: "Accept the Scribe terms in your ElevenLabs dashboard.")
    case .languageSaveFailed: String(localized: "Couldn’t save languages")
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
