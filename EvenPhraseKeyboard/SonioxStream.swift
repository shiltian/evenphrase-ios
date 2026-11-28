import Foundation

struct SonioxStream: SpeechSocketSession {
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

    var config: [String: Any] = [
      "model": modelID,
      "audio_format": "pcm_s16le",
      "sample_rate": sampleRate,
      "num_channels": 1,
      "enable_endpoint_detection": false,
    ]
    if !options.languageHints.isEmpty {
      config["language_hints"] = options.languageHints
      if strictLanguageHints { config["language_hints_strict"] = true }
    }
    var context: [String: Any] = [:]
    if !options.vocabulary.isEmpty { context["terms"] = options.vocabulary }
    if !options.recognitionContext.isEmpty { context["text"] = options.recognitionContext }
    if !context.isEmpty { config["context"] = context }
    configuration = try speechConfigurationMessage(config)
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
