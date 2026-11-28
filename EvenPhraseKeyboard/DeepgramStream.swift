import Foundation

struct DeepgramStream: SpeechSocketSession {
  private struct Response: Decodable {
    struct Channel: Decodable {
      struct Alternative: Decodable {
        let transcript: String
      }

      let alternatives: [Alternative]
    }

    let type: String
    let start: Double?
    let isFinal: Bool?
    let channel: Channel?

    enum CodingKeys: String, CodingKey {
      case type, start, channel
      case isFinal = "is_final"
    }
  }

  let provider = SpeechProvider.deepgram
  let request: URLRequest
  func finishMessage() -> SpeechMessage { .string(#"{"type":"CloseStream"}"#) }
  private let livePreview: Bool
  private let decoder = JSONDecoder()
  private var finalSegments = [Double: String]()

  init(
    modelID: String, apiKey: String, options: DictationOptions, sampleRate: Int,
    formatting: DeepgramFormattingOptions
  ) {
    livePreview = options.livePreview

    var endpoint = URLComponents()
    endpoint.scheme = "wss"
    endpoint.host = "api.deepgram.com"
    endpoint.path = "/v1/listen"
    var query = [
      URLQueryItem(name: "model", value: modelID),
      URLQueryItem(name: "language", value: "multi"),
      URLQueryItem(name: "encoding", value: "linear16"),
      URLQueryItem(name: "sample_rate", value: String(sampleRate)),
      URLQueryItem(name: "channels", value: "1"),
      URLQueryItem(name: "punctuate", value: String(formatting.punctuationEnabled)),
      URLQueryItem(name: "endpointing", value: "false"),
    ]
    if formatting.smartFormatting {
      query.append(URLQueryItem(name: "smart_format", value: "true"))
    }
    if formatting.punctuationEnabled, formatting.spokenPunctuation {
      query.append(URLQueryItem(name: "dictation", value: "true"))
    }
    if !formatting.smartFormatting, formatting.numerals {
      query.append(URLQueryItem(name: "numerals", value: "true"))
    }
    if formatting.profanityFilter {
      query.append(URLQueryItem(name: "profanity_filter", value: "true"))
    }
    if livePreview { query.append(URLQueryItem(name: "interim_results", value: "true")) }
    query += options.languageHints.map { URLQueryItem(name: "language_hint", value: $0) }
    query += options.vocabulary.map { URLQueryItem(name: "keyterm", value: $0) }
    endpoint.queryItems = query
    // Deepgram interprets a literal + as a space in a keyterm.
    endpoint.percentEncodedQuery = endpoint.percentEncodedQuery?.replacingOccurrences(
      of: "+", with: "%2B")

    var request = URLRequest(url: endpoint.url!)
    request.setValue("Token \(apiKey)", forHTTPHeaderField: "Authorization")
    self.request = request
  }

  mutating func receive(_ message: String) -> SpeechStreamEvent? {
    guard let response = try? decoder.decode(Response.self, from: Data(message.utf8)) else {
      return nil
    }
    switch response.type {
    case "Results":
      guard let start = response.start,
        let text = response.channel?.alternatives.first?.transcript
          .trimmingCharacters(in: .whitespacesAndNewlines)
      else { return nil }
      if response.isFinal == true {
        if !text.isEmpty { finalSegments[start] = text }
        return livePreview ? .preview(transcript(from: finalSegments)) : nil
      }
      guard livePreview, finalSegments[start] == nil else { return nil }
      var preview = finalSegments
      if !text.isEmpty { preview[start] = text }
      return .preview(transcript(from: preview))
    case "Metadata":
      return .transcript(transcript(from: finalSegments))
    case "Error":
      return failure()
    default:
      return nil
    }
  }

  private func transcript(from segments: [Double: String]) -> String {
    DictationText.joiningSegments(segments.keys.sorted().compactMap { segments[$0] })
  }
}
