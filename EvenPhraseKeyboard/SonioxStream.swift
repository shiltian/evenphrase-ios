import Foundation

struct SonioxStream: SpeechSocketSession {
  private struct Configuration: Encodable {
    struct Context: Encodable {
      let terms: [String]?
      let text: String?
    }

    let model: String
    let audioFormat = "pcm_s16le"
    let sampleRate: Int
    let numChannels = 1
    let enableEndpointDetection = false
    let languageHints: [String]?
    let languageHintsStrict: Bool?
    let context: Context?

    enum CodingKeys: String, CodingKey {
      case model, context
      case audioFormat = "audio_format"
      case sampleRate = "sample_rate"
      case numChannels = "num_channels"
      case enableEndpointDetection = "enable_endpoint_detection"
      case languageHints = "language_hints"
      case languageHintsStrict = "language_hints_strict"
    }
  }

  private struct Response: Decodable {
    struct Token: Decodable {
      let text: String
      let isFinal: Bool

      enum CodingKeys: String, CodingKey {
        case text
        case isFinal = "is_final"
      }
    }

    let tokens: [Token]?
    let finished: Bool?
    let errorCode: Int?

    enum CodingKeys: String, CodingKey {
      case tokens, finished
      case errorCode = "error_code"
    }
  }

  let provider = SpeechProvider.soniox
  let request: URLRequest
  let configuration: SpeechMessage?
  func finishMessage() -> SpeechMessage { .string("") }
  private let livePreview: Bool
  private let decoder = JSONDecoder()
  private var finalText = ""

  init(
    modelID: String, apiKey: String, options: DictationOptions, sampleRate: Int,
    strictLanguageHints: Bool
  ) throws {
    livePreview = options.livePreview

    var request = URLRequest(url: URL(string: "wss://stt-rt.soniox.com/transcribe-websocket")!)
    request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
    self.request = request

    let hints = options.languageHints.isEmpty ? nil : options.languageHints
    let terms = options.vocabulary.isEmpty ? nil : options.vocabulary
    let text = options.recognitionContext.isEmpty ? nil : options.recognitionContext
    configuration = try speechConfigurationMessage(
      Configuration(
        model: modelID, sampleRate: sampleRate, languageHints: hints,
        languageHintsStrict: hints != nil && strictLanguageHints ? true : nil,
        context: terms == nil && text == nil ? nil : .init(terms: terms, text: text)))
  }

  mutating func receive(_ message: String) -> SpeechStreamEvent? {
    guard let response = try? decoder.decode(Response.self, from: Data(message.utf8)) else {
      return nil
    }
    if let status = response.errorCode { return failure(status: status) }

    var interim = ""
    for token in response.tokens ?? [] where token.text != "<end>" && token.text != "<fin>" {
      if token.isFinal {
        finalText += token.text
      } else if livePreview {
        interim += token.text
      }
    }
    if response.finished == true { return .transcript(finalText) }
    if livePreview, response.tokens != nil { return .preview(finalText + interim) }
    return nil
  }
}
