import Foundation
import XCTest

@MainActor
final class SpeechAdapterTests: XCTestCase {
  private let suiteName = "EvenPhraseTests.\(UUID().uuidString)"
  private lazy var defaults = UserDefaults(suiteName: suiteName)
  private lazy var settings = VoiceSettings(defaults: defaults)

  override func tearDown() {
    UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
    super.tearDown()
  }

  func testDeepgramRequestUsesSavedRecognitionSettings() throws {
    let model = SpeechSelection(provider: .deepgram).model
    try settings.setLanguages(["en", "yue"])
    try settings.saveVocabulary(enabled: true, text: "EvenPhrase\nC++")
    try settings.setEnabled(true, for: .livePreview)
    try settings.setEnabled(true, for: .spokenPunctuation, model: model)
    try settings.setEnabled(true, for: .numerals, model: model)
    try settings.setEnabled(true, for: .profanityFilter, model: model)

    var session = try makeSession(for: model, sampleRate: 48_000)
    let components = try XCTUnwrap(
      URLComponents(url: XCTUnwrap(session.request.url), resolvingAgainstBaseURL: false))
    let query = Dictionary(grouping: components.queryItems ?? [], by: \.name)
      .mapValues { Set($0.compactMap(\.value)) }
    XCTAssertEqual(components.host, "api.deepgram.com")
    XCTAssertEqual(components.path, "/v1/listen")
    XCTAssertEqual(session.request.value(forHTTPHeaderField: "Authorization"), "Token fixture")
    XCTAssertEqual(
      query,
      [
        "model": ["nova-3"], "language": ["multi"], "encoding": ["linear16"],
        "sample_rate": ["48000"], "channels": ["1"], "endpointing": ["false"],
        "punctuate": ["true"], "dictation": ["true"], "numerals": ["true"],
        "profanity_filter": ["true"], "interim_results": ["true"],
        "language_hint": ["en", "zh-HK"], "keyterm": ["EvenPhrase", "C++"],
      ])
    XCTAssertTrue(components.percentEncodedQuery?.contains("keyterm=C%2B%2B") == true)
    XCTAssertEqual(try json(session.finishMessage())["type"] as? String, "CloseStream")

    try settings.setEnabled(true, for: .smartFormatting, model: model)
    try settings.setEnabled(false, for: .automaticPunctuation, model: model)
    let formatted = try makeSession(for: model, sampleRate: 48_000)
    let formattedURL = try XCTUnwrap(formatted.request.url)
    let formattedQuery =
      URLComponents(url: formattedURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
    XCTAssertTrue(formattedQuery.contains(URLQueryItem(name: "smart_format", value: "true")))
    XCTAssertTrue(formattedQuery.contains(URLQueryItem(name: "punctuate", value: "true")))
    XCTAssertFalse(formattedQuery.contains { $0.name == "numerals" })
  }

  func testDeepgramPreviewAndFinalTranscriptPreserveLanguageSpacing() throws {
    let model = SpeechSelection(provider: .deepgram).model
    try settings.setEnabled(true, for: .livePreview)
    var session = try makeSession(for: model, sampleRate: 48_000)

    func result(_ text: String, at start: Int, final: Bool = true) -> String {
      #"{"type":"Results","start":\#(start),"is_final":\#(final),"channel":{"alternatives":[{"transcript":"\#(text)"}]}}"#
    }

    XCTAssertEqual(session.receive(result("我今天", at: 0)), .preview("我今天"))
    XCTAssertEqual(
      session.receive(result("去了", at: 1, final: false)), .preview("我今天去了"))
    XCTAssertEqual(
      session.receive(result("去了图书馆，", at: 1)), .preview("我今天去了图书馆，"))
    XCTAssertEqual(
      session.receive(result("然后读书", at: 2)), .preview("我今天去了图书馆，然后读书"))
    _ = session.receive(result("then took", at: 3))
    _ = session.receive(result("notes.", at: 4))
    XCTAssertEqual(
      session.receive(#"{"type":"Metadata"}"#), .transcript("我今天去了图书馆，然后读书 then took notes."))
  }

  func testElevenLabsRequestUsesSavedRecognitionSettings() throws {
    let model = SpeechSelection(provider: .elevenLabs).model
    try settings.setLanguages(["en", "es", "zh", "sq"])
    try settings.saveVocabulary(enabled: true, text: "EvenPhrase\nC++")
    try settings.saveRecognitionContext(#"A talk on «C++» called "Templates""#, for: model)

    XCTAssertEqual(model.preferredSampleRate, 16_000)
    var session = try makeSession(for: model, sampleRate: 16_000)
    let components = try XCTUnwrap(
      URLComponents(url: XCTUnwrap(session.request.url), resolvingAgainstBaseURL: false))
    let query = Dictionary(grouping: components.queryItems ?? [], by: \.name)
      .mapValues { Set($0.compactMap(\.value)) }
    XCTAssertEqual(components.host, "api.elevenlabs.io")
    XCTAssertEqual(components.path, "/v1/speech-to-text/realtime")
    XCTAssertEqual(session.request.value(forHTTPHeaderField: "xi-api-key"), "fixture")
    XCTAssertEqual(
      query,
      [
        "model_id": ["scribe_v3_live"], "audio_format": ["pcm_16000"],
        "commit_strategy": ["manual"],
        "multilang_mode": ["true"], "language_code": ["en"], "secondary_languages": ["es", "zh"],
        "keyterms": ["EvenPhrase", "C++"],
      ])
    XCTAssertTrue(components.percentEncodedQuery?.contains("keyterms=C%2B%2B") == true)
    XCTAssertNil(session.configuration)
    XCTAssertFalse(session.isReady)
    XCTAssertNil(session.receive(#"{"message_type":"session_started"}"#))
    XCTAssertTrue(session.isReady)

    let pcm = Data([1, 2, 3, 4])
    let audio = try json(session.audioMessage(pcm))
    XCTAssertEqual(audio["message_type"] as? String, "input_audio_chunk")
    XCTAssertEqual(audio["sample_rate"] as? Int, 16_000)
    XCTAssertEqual(audio["audio_base_64"] as? String, pcm.base64EncodedString())
    XCTAssertEqual(audio["commit"] as? Bool, false)
    XCTAssertEqual(audio["previous_text"] as? String, #"A talk on «C++» called "Templates""#)
    XCTAssertNil(try json(session.audioMessage(pcm))["previous_text"])
  }

  func testElevenLabsCommitsLongDictationBeforeFinalizingTheLastSegment() throws {
    let model = SpeechSelection(provider: .elevenLabs).model
    try settings.setEnabled(true, for: .livePreview)
    var session = try makeSession(for: model, sampleRate: 16_000)
    _ = session.receive(#"{"message_type":"session_started"}"#)
    let secondOfAudio = Data(repeating: 1, count: 32_000)
    for _ in 0..<23 { _ = try session.audioMessage(secondOfAudio) }
    XCTAssertTrue(session.isReady)
    let periodicCommit = try json(session.audioMessage(secondOfAudio))
    XCTAssertEqual(periodicCommit["commit"] as? Bool, true)
    XCTAssertFalse(session.isReady)
    XCTAssertEqual(
      session.receive(#"{"message_type":"committed_transcript","text":"先说中文，"}"#),
      .preview("先说中文，"))
    XCTAssertTrue(session.isReady)

    let shortTail = Data(repeating: 1, count: 3_200)
    _ = try session.audioMessage(shortTail)
    XCTAssertEqual(
      session.receive(#"{"message_type":"partial_transcript","text":"再用 español"}"#),
      .preview("先说中文，再用 español"))
    let finish = try json(session.finishMessage())
    XCTAssertEqual(finish["commit"] as? Bool, true)
    let padding = try XCTUnwrap(Data(base64Encoded: XCTUnwrap(finish["audio_base_64"] as? String)))
    XCTAssertEqual(padding, Data(count: 12_800))
    XCTAssertFalse(session.isReady)
    XCTAssertEqual(
      session.receive(#"{"message_type":"committed_transcript","text":"再用 español."}"#),
      .transcript("先说中文，再用 español."))
  }

  func testElevenLabsAutoDetectAndEmptyFinalResult() throws {
    let model = SpeechSelection(provider: .elevenLabs).model
    try settings.setLanguages(["sq"])
    try settings.setEnabled(false, for: .livePreview)
    var session = try makeSession(for: model, sampleRate: 48_000)
    let url = try XCTUnwrap(session.request.url)
    let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
    XCTAssertTrue(query.contains(URLQueryItem(name: "audio_format", value: "pcm_48000")))
    XCTAssertTrue(query.contains(URLQueryItem(name: "multilang_mode", value: "true")))
    XCTAssertFalse(query.contains { ["language_code", "secondary_languages"].contains($0.name) })
    XCTAssertThrowsError(try makeSession(for: model, sampleRate: 96_000))

    _ = session.receive(#"{"message_type":"session_started"}"#)
    _ = try session.audioMessage(Data(count: 48_000))
    XCTAssertNil(session.receive(#"{"message_type":"partial_transcript","text":"Interim"}"#))
    XCTAssertEqual(try json(session.finishMessage())["audio_base_64"] as? String, "")
    XCTAssertEqual(
      session.receive(#"{"message_type":"committed_transcript","text":""}"#), .transcript(""))
  }

  func testSonioxConfigurationUsesSavedHintsAndContext() throws {
    let model = SpeechSelection(provider: .soniox).model
    try settings.setLanguages(["en", "zh", "yue"])
    try settings.saveVocabulary(enabled: true, text: "EvenPhrase\nC++")
    try settings.saveRecognitionContext("Software development", for: model)
    try settings.setEnabled(true, for: .strictLanguageHints, model: model)

    var session = try makeSession(for: model, sampleRate: 48_000)
    let configuration = try json(session.configuration)
    let context = try XCTUnwrap(configuration["context"] as? [String: Any])
    XCTAssertEqual(
      session.request.url?.absoluteString, "wss://stt-rt.soniox.com/transcribe-websocket")
    XCTAssertEqual(session.request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture")
    XCTAssertEqual(configuration["model"] as? String, "stt-rt-v6")
    XCTAssertEqual(configuration["audio_format"] as? String, "pcm_s16le")
    XCTAssertEqual(configuration["sample_rate"] as? Int, 48_000)
    XCTAssertEqual(configuration["num_channels"] as? Int, 1)
    XCTAssertEqual(configuration["enable_endpoint_detection"] as? Bool, false)
    XCTAssertEqual(Set(configuration["language_hints"] as? [String] ?? []), ["en", "zh"])
    XCTAssertEqual(configuration["language_hints_strict"] as? Bool, true)
    XCTAssertEqual(context["terms"] as? [String], ["EvenPhrase", "C++"])
    XCTAssertEqual(context["text"] as? String, "Software development")
    guard case .string("") = try session.finishMessage() else {
      return XCTFail("Soniox ends a session with an empty text message")
    }

    try settings.setLanguages(["yue"])
    let autoDetect = try makeSession(for: model, sampleRate: 48_000)
    let autoDetectConfiguration = try json(autoDetect.configuration)
    XCTAssertNil(autoDetectConfiguration["language_hints"])
    XCTAssertNil(autoDetectConfiguration["language_hints_strict"])
    XCTAssertEqual(settings.preferredLanguages.map(\.id), ["yue"])
  }

  func testOpenAIConfigurationUsesSavedRecognitionAndAudioSettings() throws {
    let model = SpeechSelection(provider: .openAI).model
    try settings.setLanguages(["en", "zh"])
    try settings.saveVocabulary(enabled: true, text: "EvenPhrase\nC++")
    try settings.saveRecognitionContext("Software development", for: model)
    try settings.setOpenAITranscriptionDelay(.low, for: model)
    try settings.setOpenAINoiseReduction(.nearField, for: model)
    try settings.setOpenAINoiseReductionStrength(0.6, for: model)

    var session = try makeSession(for: model, sampleRate: 24_000)
    let configuration = try json(session.configuration)
    let transcriptionSession = try XCTUnwrap(configuration["session"] as? [String: Any])
    let audio = try XCTUnwrap(transcriptionSession["audio"] as? [String: Any])
    let input = try XCTUnwrap(audio["input"] as? [String: Any])
    let format = try XCTUnwrap(input["format"] as? [String: Any])
    let transcription = try XCTUnwrap(input["transcription"] as? [String: Any])
    let noiseReduction = try XCTUnwrap(input["noise_reduction"] as? [String: Any])
    XCTAssertEqual(
      session.request.url?.absoluteString, "wss://api.openai.com/v1/realtime?intent=transcription")
    XCTAssertEqual(session.request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture")
    XCTAssertEqual(configuration["type"] as? String, "session.update")
    XCTAssertEqual(transcriptionSession["type"] as? String, "transcription")
    XCTAssertEqual(format["type"] as? String, "audio/pcm")
    XCTAssertEqual(format["rate"] as? Int, 24_000)
    XCTAssertTrue(input["turn_detection"] is NSNull)
    XCTAssertEqual(transcription["model"] as? String, "gpt-live-transcribe")
    XCTAssertEqual(Set(transcription["languages"] as? [String] ?? []), ["en", "cmn"])
    XCTAssertEqual(transcription["keywords"] as? [String], ["EvenPhrase", "C++"])
    XCTAssertEqual(transcription["prompt"] as? String, "Software development")
    XCTAssertEqual(transcription["delay"] as? String, "low")
    XCTAssertEqual(noiseReduction["type"] as? String, "near_field")
    XCTAssertEqual(noiseReduction["strength"] as? Double, 0.6)
    XCTAssertEqual(
      try json(session.finishMessage())["type"] as? String, "input_audio_buffer.commit")
  }

  func testOpenAINoiseReductionDefaultsToOff() throws {
    let model = SpeechSelection(provider: .openAI).model

    func audioInput() throws -> [String: Any] {
      let session = try makeSession(for: model, sampleRate: 24_000)
      let update = try json(session.configuration)
      let transcriptionSession = try XCTUnwrap(update["session"] as? [String: Any])
      let audio = try XCTUnwrap(transcriptionSession["audio"] as? [String: Any])
      return try XCTUnwrap(audio["input"] as? [String: Any])
    }

    let unset = try audioInput()
    XCTAssertTrue(unset["noise_reduction"] is NSNull)
    XCTAssertTrue(unset["turn_detection"] is NSNull)
    let transcription = try XCTUnwrap(unset["transcription"] as? [String: Any])
    XCTAssertEqual(transcription.keys.sorted(), ["model"])

    // Earlier versions offered a Provider Default choice, which OpenAI treats as off.
    defaults?.set(
      "automatic", forKey: "speech-model.\(model.provider.rawValue).\(model.id).noise-reduction")
    XCTAssertEqual(settings.openAINoiseReduction(for: model), .off)
    XCTAssertTrue(try audioInput()["noise_reduction"] is NSNull)
  }

  func testSonioxFinalTranscriptionExcludesInterimTokens() throws {
    let model = SpeechSelection(provider: .soniox).model
    try settings.setEnabled(true, for: .livePreview)
    var session = try makeSession(for: model, sampleRate: 48_000)
    XCTAssertEqual(
      session.receive(
        #"{"tokens":[{"text":"Hello","is_final":true},{"text":" there","is_final":false}]}"#),
      .preview("Hello there"))
    XCTAssertEqual(
      session.receive(
        #"{"tokens":[{"text":" world","is_final":true},{"text":"<fin>","is_final":true}],"finished":true}"#
      ),
      .transcript("Hello world"))
  }

  func testOpenAIFinalTranscriptionMatchesTheCommittedItem() throws {
    let model = SpeechSelection(provider: .openAI).model
    var session = try makeSession(for: model, sampleRate: 24_000)
    XCTAssertFalse(session.isReady)
    XCTAssertNil(session.receive(#"{"type":"session.updated"}"#))
    XCTAssertTrue(session.isReady)
    XCTAssertNil(session.receive(#"{"type":"input_audio_buffer.committed","item_id":"expected"}"#))
    XCTAssertNil(
      session.receive(
        #"{"type":"conversation.item.input_audio_transcription.completed","item_id":"other","transcript":"Wrong item"}"#
      ))
    XCTAssertEqual(
      session.receive(
        #"{"type":"conversation.item.input_audio_transcription.completed","item_id":"expected","transcript":"Hello world"}"#
      ),
      .transcript("Hello world"))
  }

  private func makeSession(for model: SpeechModel, sampleRate: Int) throws
    -> any SpeechSocketSession
  {
    try SpeechStreamFactory.makeSession(
      model: model, apiKey: "fixture", options: settings.dictationOptions(for: model),
      sampleRate: sampleRate)
  }

  private func json(_ message: SpeechMessage?) throws -> [String: Any] {
    guard case .string(let text)? = message else {
      XCTFail("Expected a JSON text message")
      throw URLError(.cannotDecodeContentData)
    }
    return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
  }
}
