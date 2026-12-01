import Foundation

struct OpenAIStream: SpeechSocketSession {
  private struct SessionUpdate: Encodable {
    struct Session: Encodable {
      let type = "transcription"
      let audio: Audio
    }

    struct Audio: Encodable {
      let input: AudioInput
    }

    struct AudioInput: Encodable {
      struct Format: Encodable {
        let type = "audio/pcm"
        let rate: Int
      }

      struct Transcription: Encodable {
        let model: String
        let languages: [String]?
        let keywords: [String]?
        let prompt: String?
        let delay: String?
      }

      struct NoiseReduction: Encodable {
        let type: String
        let strength: Double
      }

      let format: Format
      let transcription: Transcription
      let noiseReduction: OpenAINoiseReduction
      let noiseReductionStrength: Double

      enum CodingKeys: String, CodingKey {
        case format, transcription
        case turnDetection = "turn_detection"
        case noiseReduction = "noise_reduction"
      }

      func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(format, forKey: .format)
        try container.encode(transcription, forKey: .transcription)
        try container.encodeNil(forKey: .turnDetection)
        switch noiseReduction {
        case .automatic:
          break
        case .off:
          try container.encodeNil(forKey: .noiseReduction)
        case .nearField, .farField:
          try container.encode(
            NoiseReduction(type: noiseReduction.rawValue, strength: noiseReductionStrength),
            forKey: .noiseReduction)
        }
      }
    }

    let type = "session.update"
    let session: Session
  }

  private struct Response: Decodable {
    struct Detail: Decodable {
      let code: String?
    }

    let type: String
    let itemID: String?
    let delta: String?
    let transcript: String?
    let error: Detail?

    enum CodingKeys: String, CodingKey {
      case type, delta, transcript, error
      case itemID = "item_id"
    }
  }

  let provider = SpeechProvider.openAI
  let request: URLRequest
  let configuration: SpeechMessage?
  func finishMessage() -> SpeechMessage { .string(#"{"type":"input_audio_buffer.commit"}"#) }
  // Realtime commits require at least 100 ms of mono PCM16.
  let minimumAudioBytes = 4_800
  private(set) var isReady = false
  private let livePreview: Bool
  private let decoder = JSONDecoder()
  private var preview = ""
  private var committedItem: String?
  private var earlyFinal: (itemID: String, text: String)?

  init(
    modelID: String, apiKey: String, options: DictationOptions, sampleRate: Int,
    delay: OpenAITranscriptionDelay, noiseReduction: OpenAINoiseReduction,
    noiseReductionStrength: Double
  ) throws {
    guard sampleRate == 24_000 else { throw DictationIssue.unsupportedMicrophoneFormat }
    livePreview = options.livePreview

    var request = URLRequest(
      url: URL(string: "wss://api.openai.com/v1/realtime?intent=transcription")!)
    request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
    self.request = request

    let input = SessionUpdate.AudioInput(
      format: .init(rate: sampleRate),
      transcription: .init(
        model: modelID,
        languages: options.languageHints.isEmpty ? nil : options.languageHints,
        keywords: options.vocabulary.isEmpty ? nil : options.vocabulary,
        prompt: options.recognitionContext.isEmpty ? nil : options.recognitionContext,
        delay: delay == .automatic ? nil : delay.rawValue),
      noiseReduction: noiseReduction, noiseReductionStrength: noiseReductionStrength)
    configuration = try speechConfigurationMessage(
      SessionUpdate(session: .init(audio: .init(input: input))))
  }

  func audioMessage(_ pcm: Data) -> SpeechMessage {
    .string(#"{"type":"input_audio_buffer.append","audio":"\#(pcm.base64EncodedString())"}"#)
  }

  mutating func receive(_ message: String) -> SpeechStreamEvent? {
    guard let response = try? decoder.decode(Response.self, from: Data(message.utf8)) else {
      return nil
    }
    switch response.type {
    case "session.updated", "transcription_session.updated":
      isReady = true
    case "conversation.item.input_audio_transcription.delta":
      if livePreview, let delta = response.delta {
        preview += delta
        return .preview(preview)
      }
    case "input_audio_buffer.committed":
      committedItem = response.itemID
      if let earlyFinal, earlyFinal.itemID == committedItem {
        return .transcript(earlyFinal.text)
      }
    case "conversation.item.input_audio_transcription.completed":
      guard let item = response.itemID, let transcript = response.transcript else { return nil }
      if item == committedItem { return .transcript(transcript) }
      if committedItem == nil { earlyFinal = (item, transcript) }
    case "error", "conversation.item.input_audio_transcription.failed":
      switch response.error?.code {
      case "invalid_api_key", "insufficient_permissions": return failure(status: 401)
      case "insufficient_quota": return failure(status: 402)
      case "rate_limit_exceeded": return failure(status: 429)
      case "input_audio_buffer_commit_empty": return .transcript("")
      default: return failure()
      }
    default:
      break
    }
    return nil
  }
}
