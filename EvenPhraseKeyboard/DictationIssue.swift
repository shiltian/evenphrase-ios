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
    case .fullAccess: String(localized: "Allow Full Access to dictate")
    case .missingKey(let provider): String(localized: "Add your \(provider.title) API key")
    case .rejectedKey(let provider):
      String(localized: "\(provider.title) didn’t accept your API key")
    case .keyUnavailable: String(localized: "Couldn’t read your API key. Try again.")
    case .microphonePermission: String(localized: "Allow microphone access to dictate")
    case .microphoneUnavailable: String(localized: "Microphone unavailable. Try again.")
    case .microphoneDidNotStart: String(localized: "Couldn’t start the microphone. Try again.")
    case .microphoneInterrupted: String(localized: "Dictation was interrupted. Try again.")
    case .microphoneDidNotStop: String(localized: "Couldn’t finish dictation. Try again.")
    case .unsupportedMicrophoneFormat: String(localized: "This microphone isn’t supported")
    case .transcriptionTimeout: String(localized: "Transcription took too long. Try again.")
    case .noSpeech: String(localized: "Didn’t catch that. Try again.")
    case .dictationDiscarded:
      String(
        localized: "Dictation canceled",
        comment: "Typing, editing, or changing fields canceled a dictation before insertion.")
    case .connectionTooSlow: String(localized: "Connection is too slow. Try again.")
    case .billing(let provider):
      String(localized: "Check your \(provider.title) billing or budget")
    case .usageLimit(let provider):
      String(localized: "You’ve reached your \(provider.title) usage limit")
    case .transcriptionFailed(let provider):
      String(localized: "\(provider.title) couldn’t transcribe that")
    case .disconnected(let provider):
      String(localized: "Lost connection to \(provider.title). Try again.")
    case .elevenLabsTermsNotAccepted:
      String(localized: "Accept the Scribe terms in your ElevenLabs account")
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
