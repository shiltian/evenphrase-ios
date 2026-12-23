#if DEBUG && targetEnvironment(simulator)
  import Foundation

  @MainActor
  final class SimulatedSpeechSocket: SpeechSocket {
    let response: URLResponse? = nil
    private let stream = AsyncStream<SpeechMessage>.makeStream()
    private lazy var iterator = stream.stream.makeAsyncIterator()
    private let provider: SpeechProvider
    private let validRequest: Bool
    private var configured = false
    private var hasSignal = false

    init(provider: SpeechProvider, request: URLRequest) {
      self.provider = provider
      let authorization = request.value(forHTTPHeaderField: "Authorization")
      let query = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?
        .queryItems
      switch provider {
      case .deepgram:
        validRequest =
          request.url?.host == "api.deepgram.com"
          && query?.contains(URLQueryItem(name: "model", value: "nova-3")) == true
          && authorization?.hasPrefix("Token ") == true
      case .elevenLabs:
        validRequest =
          request.url?.host == "api.elevenlabs.io"
          && request.url?.path == "/v1/speech-to-text/realtime"
          && query?.contains(URLQueryItem(name: "model_id", value: "scribe_v3_live")) == true
          && query?.contains(URLQueryItem(name: "commit_strategy", value: "manual")) == true
          && request.value(forHTTPHeaderField: "xi-api-key")?.isEmpty == false
      case .soniox:
        validRequest =
          request.url?.host == "stt-rt.soniox.com" && authorization?.hasPrefix("Bearer ") == true
      case .openAI:
        validRequest =
          request.url?.absoluteString == "wss://api.openai.com/v1/realtime?intent=transcription"
          && authorization?.hasPrefix("Bearer ") == true
      }
    }

    func resume() {
      if provider == .elevenLabs, validRequest {
        reply(#"{"message_type":"session_started"}"#)
      }
    }

    func send(_ message: SpeechMessage) async throws {
      guard validRequest else { throw URLError(.badURL) }
      switch (provider, message) {
      case (.deepgram, .data(let pcm)):
        recordAudio(pcm)
      case (.elevenLabs, .string(let text)):
        try handleElevenLabs(object(text))
      case (.soniox, .data(let pcm)) where configured:
        recordAudio(pcm)
      case (.deepgram, .string(#"{"type":"CloseStream"}"#)):
        // Answer after a network-like delay, so tests cover a final transcript that arrives
        // after iOS hides the keyboard.
        try await Task.sleep(for: .seconds(1.5))
        if hasSignal {
          reply(
            #"{"type":"Results","start":1,"is_final":true,"channel":{"alternatives":[{"transcript":"the keyboard."}]}}"#
          )
          reply(
            #"{"type":"Results","start":0,"is_final":false,"channel":{"alternatives":[{"transcript":"Interim text"}]}}"#
          )
          reply(
            #"{"type":"Results","start":0,"is_final":true,"channel":{"alternatives":[{"transcript":"Hello from"}]}}"#
          )
        }
        reply(#"{"type":"Metadata"}"#)
        stream.continuation.finish()
      case (.soniox, .string("")) where configured:
        if hasSignal {
          reply(#"{"tokens":[{"text":" the keyboard.","is_final":true}],"finished":true}"#)
        } else {
          reply(#"{"finished":true}"#)
        }
        stream.continuation.finish()
      case (.soniox, .string(let text)) where !configured:
        let config = try object(text)
        guard config["model"] as? String == "stt-rt-v6",
          config["audio_format"] as? String == "pcm_s16le",
          config["num_channels"] as? Int == 1,
          (config["sample_rate"] as? Int ?? 0) > 0,
          config["enable_endpoint_detection"] as? Bool == false
        else { throw URLError(.cannotParseResponse) }
        configured = true
      case (.openAI, .string(let text)):
        try handleOpenAI(object(text))
      default:
        throw URLError(.cannotParseResponse)
      }
    }

    private func handleElevenLabs(_ message: [String: Any]) throws {
      guard message["message_type"] as? String == "input_audio_chunk",
        message["sample_rate"] as? Int == 16_000,
        let data = message["audio_base_64"] as? String, let pcm = Data(base64Encoded: data),
        let commit = message["commit"] as? Bool
      else { throw URLError(.cannotParseResponse) }
      recordAudio(pcm)
      if commit {
        let transcript = hasSignal ? "Hello from the keyboard." : ""
        reply(#"{"message_type":"committed_transcript","text":"\#(transcript)"}"#)
        hasSignal = false
      }
    }

    private func handleOpenAI(_ message: [String: Any]) throws {
      switch message["type"] as? String {
      case "session.update" where !configured:
        guard let session = message["session"] as? [String: Any],
          session["type"] as? String == "transcription",
          let audio = session["audio"] as? [String: Any],
          let input = audio["input"] as? [String: Any],
          let format = input["format"] as? [String: Any],
          format["type"] as? String == "audio/pcm", format["rate"] as? Int == 24_000,
          let transcription = input["transcription"] as? [String: Any],
          transcription["model"] as? String == "gpt-live-transcribe",
          input["turn_detection"] is NSNull
        else { throw URLError(.cannotParseResponse) }
        configured = true
        reply(#"{"type":"session.updated","session":{"type":"transcription"}}"#)
      case "input_audio_buffer.append" where configured:
        guard let data = message["audio"] as? String, let pcm = Data(base64Encoded: data) else {
          throw URLError(.cannotDecodeContentData)
        }
        recordAudio(pcm)
      case "input_audio_buffer.commit" where configured:
        reply(#"{"type":"input_audio_buffer.committed","item_id":"fixture"}"#)
        let transcript = hasSignal ? "Hello from the keyboard." : ""
        reply(
          #"{"type":"conversation.item.input_audio_transcription.completed","item_id":"fixture","transcript":"\#(transcript)"}"#
        )
        stream.continuation.finish()
      default:
        throw URLError(.cannotParseResponse)
      }
    }

    private func recordAudio(_ pcm: Data) {
      guard !hasSignal, pcm.contains(where: { $0 != 0 }) else { return }
      hasSignal = true
      switch provider {
      case .deepgram:
        reply(
          #"{"type":"Results","start":0,"is_final":false,"channel":{"alternatives":[{"transcript":"Hello from"}]}}"#
        )
      case .elevenLabs:
        reply(#"{"message_type":"partial_transcript","text":"Hello from"}"#)
      case .soniox:
        reply(
          #"{"tokens":[{"text":"Hello","is_final":true},{"text":" from","is_final":true},{"text":" a keyboard","is_final":false}]}"#
        )
      case .openAI:
        reply(
          #"{"type":"conversation.item.input_audio_transcription.delta","item_id":"fixture","delta":"Hello from"}"#
        )
      }
    }

    private func object(_ text: String) throws -> [String: Any] {
      guard let value = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
      else {
        throw URLError(.cannotParseResponse)
      }
      return value
    }

    private func reply(_ text: String) {
      stream.continuation.yield(.string(text))
    }

    func receive() async throws -> SpeechMessage {
      var next = iterator
      let message = await next.next(isolation: #isolation)
      iterator = next
      guard let message else { throw URLError(.networkConnectionLost) }
      return message
    }

    func cancel(with closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
      stream.continuation.finish()
    }
  }
#endif
