import Foundation
import XCTest

@MainActor
final class WebSocketSpeechStreamTests: XCTestCase {
  func testStopBeforeProviderReadyDrainsPacketsInOrderThenCommits() async {
    let socket = TestSocket()
    let session = TestSession()
    let configurationSent = expectation(description: "Configuration sent")
    let finishSent = expectation(description: "Finish sent")
    let transcriptReceived = expectation(description: "Final transcript received")
    var events: [SpeechStreamEvent] = []
    socket.onSend = { frame in
      switch frame {
      case .text("configure"):
        configurationSent.fulfill()
      case .text("finish"):
        XCTAssertTrue(session.isReady)
        finishSent.fulfill()
      case .audio:
        XCTAssertTrue(session.isReady)
      default:
        XCTFail("Unexpected frame")
      }
    }
    let stream = WebSocketSpeechStream(session: session, sampleRate: 16_000, socket: socket) {
      events.append($0)
      if case .transcript = $0 { transcriptReceived.fulfill() }
    }
    defer { stream.cancel() }
    stream.connect()
    await fulfillment(of: [configurationSent], timeout: 2)

    let first = Data([1, 0])
    let second = Data([2, 0])
    stream.append(first)
    stream.append(second)
    stream.finish()
    XCTAssertEqual(socket.frames, [.text("configure")])

    socket.reply("ready")
    await fulfillment(of: [finishSent], timeout: 2)
    XCTAssertEqual(
      socket.frames, [.text("configure"), .audio(first), .audio(second), .text("finish")])

    socket.reply("final")
    socket.reply("final")
    await fulfillment(of: [transcriptReceived], timeout: 2)
    XCTAssertEqual(events, [.sendingAudio, .transcript("Final")])
    XCTAssertEqual(socket.cancelCount, 1)
  }

  func testBufferOverflowClosesTheSocketWithoutSendingQueuedAudio() {
    let socket = TestSocket()
    let session = TestSession()
    var events: [SpeechStreamEvent] = []
    let stream = WebSocketSpeechStream(session: session, sampleRate: 16_000, socket: socket) {
      events.append($0)
    }
    stream.connect()
    stream.append(Data(count: 16_000 * MemoryLayout<Int16>.size * 3))
    XCTAssertTrue(events.isEmpty)
    stream.append(Data([1, 0]))
    socket.reply("ready")

    XCTAssertEqual(events, [.failed(.connectionTooSlow)])
    XCTAssertTrue(socket.frames.isEmpty)
    XCTAssertEqual(socket.cancelCount, 1)
  }

  func testProviderFailureWhileWaitingForReadinessDiscardsAudio() async {
    let socket = TestSocket()
    let session = TestSession()
    let failed = expectation(description: "Provider error received")
    var events: [SpeechStreamEvent] = []
    let stream = WebSocketSpeechStream(session: session, sampleRate: 16_000, socket: socket) {
      events.append($0)
      if case .failed = $0 { failed.fulfill() }
    }
    defer { stream.cancel() }
    stream.connect()
    stream.append(Data([1, 0]))
    socket.reply("rejected")

    await fulfillment(of: [failed], timeout: 2)
    XCTAssertEqual(events, [.failed(.rejectedKey(.deepgram))])
    XCTAssertFalse(socket.frames.contains(.audio(Data([1, 0]))))
    XCTAssertEqual(socket.cancelCount, 1)
  }

  func testFailedHandshakesReportHTTPStatus() async {
    let cases: [(Int?, DictationIssue)] = [
      (401, .rejectedKey(.deepgram)),
      (402, .billing(.deepgram)),
      (403, .rejectedKey(.deepgram)),
      (429, .usageLimit(.deepgram)),
      (500, .disconnected(.deepgram)),
      (nil, .disconnected(.deepgram)),
    ]
    for (status, issue) in cases {
      let socket = TestSocket()
      let session = TestSession()
      let failed = expectation(description: "Connection failure for \(String(describing: status))")
      var events: [SpeechStreamEvent] = []
      let stream = WebSocketSpeechStream(session: session, sampleRate: 16_000, socket: socket) {
        events.append($0)
        if case .failed = $0 { failed.fulfill() }
      }
      defer { stream.cancel() }
      stream.connect()
      stream.append(Data([1, 0]))
      socket.failHandshake(status: status, url: session.request.url!)

      await fulfillment(of: [failed], timeout: 2)
      XCTAssertEqual(events, [.failed(issue)], "Status \(String(describing: status))")
      XCTAssertFalse(socket.frames.contains(.audio(Data([1, 0]))))
      XCTAssertEqual(socket.cancelCount, 1)
    }
  }

  @MainActor
  private final class TestSession: SpeechSocketSession {
    let provider = SpeechProvider.deepgram
    let request = URLRequest(url: URL(string: "wss://fixture.invalid/")!)
    let configuration: SpeechMessage? = .string("configure")
    private(set) var isReady = false

    func finishMessage() -> SpeechMessage { .string("finish") }

    func receive(_ message: String) -> SpeechStreamEvent? {
      switch message {
      case "ready":
        isReady = true
        return nil
      case "final":
        return .transcript("  Final  ")
      case "rejected":
        return failure(status: 401)
      default:
        return nil
      }
    }
  }

  @MainActor
  private final class TestSocket: SpeechSocket {
    enum Frame: Equatable {
      case text(String)
      case audio(Data)
    }

    private let messages = AsyncStream<SpeechMessage>.makeStream()
    private lazy var iterator = messages.stream.makeAsyncIterator()
    private(set) var response: URLResponse?
    private(set) var frames: [Frame] = []
    private(set) var cancelCount = 0
    var onSend: ((Frame) -> Void)?

    func resume() {}

    func send(_ message: SpeechMessage) async throws {
      let frame: Frame
      switch message {
      case .data(let audio): frame = .audio(audio)
      case .string(let text): frame = .text(text)
      @unknown default: throw URLError(.cannotParseResponse)
      }
      frames.append(frame)
      onSend?(frame)
    }

    func receive() async throws -> SpeechMessage {
      var next = iterator
      let message = await next.next(isolation: #isolation)
      iterator = next
      guard let message else { throw URLError(.networkConnectionLost) }
      return message
    }

    func reply(_ text: String) {
      messages.continuation.yield(.string(text))
    }

    func failHandshake(status: Int?, url: URL) {
      if let status {
        response = HTTPURLResponse(
          url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)
      }
      messages.continuation.finish()
    }

    func cancel(with closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
      cancelCount += 1
      messages.continuation.finish()
    }
  }
}
