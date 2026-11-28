import Foundation

struct ElevenLabsStream: SpeechSocketSession {
  private enum State {
    case connecting, streaming, committing, finishing
  }

  private enum SetupError: LocalizedError {
    case unsupportedSampleRate

    var errorDescription: String? { String(localized: "Unsupported microphone format") }
  }

  private struct AudioChunk: Encodable {
    let messageType = "input_audio_chunk"
    let pcm: Data
    let sampleRate: Int
    let commit: Bool
    let previousText: String?

    enum CodingKeys: String, CodingKey {
      case messageType = "message_type"
      case pcm = "audio_base_64"
      case sampleRate = "sample_rate"
      case commit
      case previousText = "previous_text"
    }
  }

  private struct Response: Decodable {
    let messageType: String
    let text: String?

    enum CodingKeys: String, CodingKey {
      case messageType = "message_type"
      case text
    }
  }

  let provider = SpeechProvider.elevenLabs
  let request: URLRequest
  var isReady: Bool { state == .streaming }

  private let sampleRate: Int
  private let livePreview: Bool
  private let encoder = JSONEncoder()
  private let decoder = JSONDecoder()
  private var state = State.connecting
  private var previousText: String?
  private var segmentBytes = 0
  private var committedSegments = [String]()

  init(modelID: String, apiKey: String, options: DictationOptions, sampleRate: Int) throws {
    guard [8_000, 16_000, 22_050, 24_000, 44_100, 48_000].contains(sampleRate) else {
      throw SetupError.unsupportedSampleRate
    }
    self.sampleRate = sampleRate
    livePreview = options.livePreview
    previousText = options.recognitionContext.isEmpty ? nil : options.recognitionContext

    var endpoint = URLComponents()
    endpoint.scheme = "wss"
    endpoint.host = "api.elevenlabs.io"
    endpoint.path = "/v1/speech-to-text/realtime"
    var query = [
      URLQueryItem(name: "model_id", value: modelID),
      URLQueryItem(name: "audio_format", value: "pcm_\(sampleRate)"),
      URLQueryItem(name: "commit_strategy", value: "manual"),
    ]
    let languages = options.languageHints.sorted()
    if let primary = languages.first {
      query.append(URLQueryItem(name: "language_code", value: primary))
      query += languages.dropFirst().map { URLQueryItem(name: "secondary_languages", value: $0) }
    }
    if languages.count != 1 {
      query.append(URLQueryItem(name: "multilang_mode", value: "true"))
    }
    query += options.vocabulary.map { URLQueryItem(name: "keyterms", value: $0) }
    endpoint.queryItems = query
    endpoint.percentEncodedQuery = endpoint.percentEncodedQuery?.replacingOccurrences(
      of: "+", with: "%2B")

    var request = URLRequest(url: endpoint.url!)
    request.setValue(apiKey, forHTTPHeaderField: "xi-api-key")
    self.request = request
  }

  mutating func audioMessage(_ pcm: Data) throws -> SpeechMessage {
    segmentBytes += pcm.count
    // Commit before the server's roughly 36-second limit and wait for its reply before sending
    // the next segment. Committed transcripts carry no identifier that could distinguish a
    // periodic commit from the final one.
    let commit = segmentBytes >= sampleRate * MemoryLayout<Int16>.size * 24
    if commit { state = .committing }
    let message = try chunk(pcm, commit: commit, previousText: previousText)
    previousText = nil
    return message
  }

  mutating func finishMessage() throws -> SpeechMessage {
    state = .finishing
    // Pad a short last segment to half a second so the server can accept the commit.
    let paddingBytes = max(0, sampleRate * MemoryLayout<Int16>.size / 2 - segmentBytes)
    return try chunk(Data(count: paddingBytes), commit: true)
  }

  mutating func receive(_ message: String) -> SpeechStreamEvent? {
    guard let response = try? decoder.decode(Response.self, from: Data(message.utf8)) else {
      return nil
    }
    switch response.messageType {
    case "session_started":
      if state == .connecting { state = .streaming }
      return nil
    case "partial_transcript":
      guard livePreview, let text = response.text else { return nil }
      return .preview(
        DictationText.joiningSegments(
          committedSegments + [text.trimmingCharacters(in: .whitespacesAndNewlines)]))
    case "committed_transcript":
      guard let text = response.text?.trimmingCharacters(in: .whitespacesAndNewlines) else {
        return failure()
      }
      if !text.isEmpty { committedSegments.append(text) }
      let transcript = DictationText.joiningSegments(committedSegments)
      if state == .finishing { return .transcript(transcript) }
      if state == .committing {
        segmentBytes = 0
        state = .streaming
      }
      return livePreview ? .preview(transcript) : nil
    case "auth_error":
      return failure(status: 401)
    case "quota_exceeded":
      return failure(status: 402)
    case "rate_limited":
      return failure(status: 429)
    case "unaccepted_terms":
      return .failed(
        .message(String(localized: "Accept the Scribe terms in your ElevenLabs dashboard.")))
    case "transcriber_error", "input_error", "invalid_request", "error", "commit_throttled",
      "queue_overflow", "resource_exhausted", "session_time_limit_exceeded", "chunk_size_exceeded",
      "insufficient_audio_activity":
      return failure()
    default:
      return nil
    }
  }

  private func chunk(_ pcm: Data, commit: Bool, previousText: String? = nil) throws -> SpeechMessage
  {
    let data = try encoder.encode(
      AudioChunk(pcm: pcm, sampleRate: sampleRate, commit: commit, previousText: previousText))
    return .string(String(decoding: data, as: UTF8.self))
  }
}
