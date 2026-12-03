import Foundation
import Synchronization
import XCTest

@MainActor
final class DictationSessionTests: XCTestCase {
  func testFixedRateConnectsBeforeCaptureAndWaitsForItsFormat() {
    let fixture = Fixture(provider: .elevenLabs)
    let session = fixture.start()
    defer { session.cancel() }

    XCTAssertEqual(fixture.connectionRates, [16_000])
    XCTAssertEqual(fixture.stream.connectCount, 1)
    session.appendAudio(fixture.pcm, peak: 0)
    XCTAssertTrue(fixture.stream.audio.isEmpty)

    session.acceptFormat(sampleRate: 16_000)
    session.appendAudio(fixture.pcm, peak: 0)

    XCTAssertEqual(fixture.connectionRates, [16_000])
    XCTAssertEqual(fixture.stream.connectCount, 1)
    XCTAssertEqual(fixture.stream.audio, [fixture.pcm])
    XCTAssertEqual(fixture.events.first, .listening)
  }

  func testFixedRateMismatchClosesTheSocketAndCapture() {
    let fixture = Fixture(provider: .openAI)
    let session = fixture.start()

    session.acceptFormat(sampleRate: 48_000)
    session.appendAudio(fixture.pcm, peak: 0)
    fixture.stream.receive?(.transcript("Late transcript"))

    XCTAssertEqual(fixture.connectionRates, [24_000])
    XCTAssertTrue(fixture.stream.audio.isEmpty)
    XCTAssertEqual(fixture.stream.cancelCount, 1)
    XCTAssertEqual(
      fixture.events,
      [.ended(.failed(.unsupportedMicrophoneFormat), stopCapture: true)])
  }

  func testVariableRateWaitsForCaptureFormat() {
    let fixture = Fixture(provider: .deepgram)
    let session = fixture.start()
    defer { session.cancel() }
    XCTAssertTrue(fixture.connectionRates.isEmpty)

    session.acceptFormat(sampleRate: 48_000)
    session.acceptFormat(sampleRate: 16_000)
    XCTAssertEqual(fixture.connectionRates, [48_000])
  }

  func testStopDrainsAudioAndDeliversOnlyOneFinalTranscript() {
    let fixture = Fixture()
    let session = fixture.startListening()
    fixture.stream.receive?(.transcript("Before Stop"))

    session.stop()
    fixture.stream.receive?(.transcript("Before capture drained"))
    session.appendAudio(fixture.pcm, peak: 0)
    session.microphoneDrained()
    session.microphoneDrained()
    session.appendAudio(fixture.pcm, peak: 0)
    fixture.stream.receive?(.transcript("Final"))
    fixture.stream.receive?(.transcript("Duplicate"))

    XCTAssertEqual(fixture.stream.audio, [fixture.pcm, fixture.pcm])
    XCTAssertEqual(fixture.stream.finishCount, 1)
    XCTAssertEqual(fixture.stream.cancelCount, 1)
    XCTAssertEqual(
      fixture.events,
      [.listening, .audioLevel(0), .finishing, .ended(.transcript("Final"), stopCapture: false)])
  }

  func testFinalTranscriptChecksFocusAgainAfterStop() {
    let fixture = Fixture()
    let session = fixture.startListening()
    session.stop()
    session.microphoneDrained()

    fixture.focusedTarget = .init(document: UUID(), before: nil, selection: nil, after: nil)
    fixture.stream.receive?(.transcript("For the original field"))

    XCTAssertEqual(fixture.stream.cancelCount, 1)
    XCTAssertEqual(
      fixture.events.last, .ended(.failed(.dictationDiscarded), stopCapture: false))
  }

  func testHeldTranscriptWaitsForTheReturnedField() {
    let fixture = Fixture()
    let session = fixture.startListening()
    session.stop()
    session.holdTranscript()
    session.microphoneDrained()

    fixture.focusedTarget = nil
    session.checkTarget()
    fixture.stream.receive?(.transcript("Spoken before the lock"))
    fixture.clock.advance(by: .seconds(8))
    XCTAssertEqual(fixture.events.last, .finishing)

    // The returned field has a new document identifier but the same surrounding text.
    let returned = DictationSession.Target(
      document: UUID(), before: nil, selection: nil, after: nil)
    fixture.focusedTarget = returned
    session.releaseTranscript()
    XCTAssertFalse(session.holdsTranscript)
    XCTAssertEqual(session.target, returned)
    XCTAssertEqual(
      fixture.events.last, .ended(.transcript("Spoken before the lock"), stopCapture: false))
  }

  func testReleasedTranscriptIsDiscardedWhenTheTextChanged() {
    let fixture = Fixture()
    let session = fixture.startListening()
    session.stop()
    session.holdTranscript()
    session.microphoneDrained()
    fixture.stream.receive?(.transcript("For the original field"))

    fixture.focusedTarget = .init(
      document: fixture.target.document, before: "Other text", selection: nil, after: nil)
    session.releaseTranscript()

    XCTAssertEqual(
      fixture.events.last, .ended(.failed(.dictationDiscarded), stopCapture: false))
  }

  func testReleaseBeforeTheTranscriptChecksTheReturnedField() {
    let fixture = Fixture()
    let session = fixture.startListening()
    session.holdTranscript()
    XCTAssertFalse(session.holdsTranscript, "Only a stopped session holds its transcript")

    session.stop()
    session.holdTranscript()
    session.microphoneDrained()
    fixture.focusedTarget = .init(document: UUID(), before: nil, selection: nil, after: nil)
    session.releaseTranscript()
    session.checkTarget()
    fixture.stream.receive?(.transcript("After returning"))

    XCTAssertEqual(fixture.events.last, .ended(.transcript("After returning"), stopCapture: false))
  }

  func testFocusChangeClosesCaptureBeforeStop() {
    let fixture = Fixture()
    let session = fixture.startListening()
    fixture.focusedTarget = nil
    session.checkTarget()
    session.stop()
    fixture.stream.receive?(.transcript("Late transcript"))

    XCTAssertEqual(fixture.stream.finishCount, 0)
    XCTAssertEqual(fixture.stream.cancelCount, 1)
    XCTAssertEqual(
      fixture.events,
      [.listening, .audioLevel(0), .ended(.failed(.dictationDiscarded), stopCapture: true)])
  }

  func testDiscardBeforeListeningEndsSilently() {
    let fixture = Fixture()
    let session = fixture.start()

    session.discard()

    XCTAssertEqual(fixture.stream.cancelCount, 1)
    XCTAssertEqual(fixture.events, [.ended(.cancelled, stopCapture: true)])
  }

  func testStopDuringStartupCancelsEarlyConnection() {
    let fixture = Fixture()
    let session = fixture.start()

    session.stop()
    session.acceptFormat(sampleRate: 16_000)
    session.appendAudio(fixture.pcm, peak: 0)

    XCTAssertTrue(fixture.stream.audio.isEmpty)
    XCTAssertEqual(fixture.stream.finishCount, 0)
    XCTAssertEqual(fixture.stream.cancelCount, 1)
    XCTAssertEqual(fixture.events, [.ended(.cancelled, stopCapture: true)])
  }

  func testMicrophoneCloseWithoutDrainingCancelsFinalization() {
    let fixture = Fixture()
    let session = fixture.startListening()

    session.stop()
    session.microphoneDidStop()
    session.microphoneDrained()

    XCTAssertEqual(fixture.stream.finishCount, 0)
    XCTAssertEqual(fixture.stream.cancelCount, 1)
    XCTAssertEqual(
      fixture.events.last,
      .ended(.failed(.microphoneDidNotStop), stopCapture: false))
  }

  func testMicrophoneStartupTimesOutAtSixSeconds() async {
    let fixture = Fixture()
    let session = fixture.start()
    defer { session.cancel() }

    for _ in 1...5 {
      guard await advanceToNextWatchdogCheck(fixture) else { return }
    }
    XCTAssertTrue(fixture.events.isEmpty)
    XCTAssertEqual(fixture.stream.cancelCount, 0)

    let timedOut = expect(.ended(.failed(.microphoneDidNotStart), stopCapture: true), from: fixture)
    fixture.clock.advance(by: .seconds(1))

    await fulfillment(of: [timedOut], timeout: 2)
    XCTAssertEqual(fixture.stream.cancelCount, 1)
  }

  func testAudioGapInterruptsCaptureAfterTwoSeconds() async {
    let fixture = Fixture()
    let session = fixture.startListening()
    defer { session.cancel() }

    for _ in 1...3 {
      guard await advanceToNextWatchdogCheck(fixture) else { return }
      session.appendAudio(fixture.pcm, peak: 0)
    }
    guard await advanceToNextWatchdogCheck(fixture) else { return }
    XCTAssertEqual(fixture.stream.cancelCount, 0)

    let interrupted = expect(
      .ended(.failed(.microphoneInterrupted), stopCapture: true), from: fixture)
    fixture.clock.advance(by: .seconds(1))

    await fulfillment(of: [interrupted], timeout: 2)
    XCTAssertEqual(fixture.stream.cancelCount, 1)
    XCTAssertEqual(fixture.stream.finishCount, 0)
  }

  func testRecordingLimitStopsAndDrainsLikeManualStop() async {
    let fixture = Fixture()
    let session = fixture.startListening()
    defer { session.cancel() }

    for _ in 1..<120 {
      guard await advanceToNextWatchdogCheck(fixture) else { return }
      session.appendAudio(fixture.pcm, peak: 0)
    }
    XCTAssertFalse(fixture.events.contains(.finishing))
    XCTAssertEqual(fixture.stream.cancelCount, 0)

    let finishing = expect(.finishing, from: fixture)
    fixture.clock.advance(by: .seconds(1))

    await fulfillment(of: [finishing], timeout: 2)
    XCTAssertEqual(fixture.stream.finishCount, 0)
    session.appendAudio(fixture.pcm, peak: 0)
    session.microphoneDrained()
    fixture.stream.receive?(.transcript("Final at the recording limit"))

    XCTAssertEqual(fixture.stream.audio.count, 121)
    XCTAssertEqual(fixture.stream.finishCount, 1)
    XCTAssertEqual(
      fixture.events.last, .ended(.transcript("Final at the recording limit"), stopCapture: false))
  }

  func testTranscriptionWaitTimesOutEightSecondsAfterStop() async {
    let fixture = Fixture()
    let timedOut = expect(.ended(.failed(.transcriptionTimeout), stopCapture: false), from: fixture)
    let session = fixture.startListening()
    defer { session.cancel() }

    session.stop()
    session.microphoneDrained()
    fixture.clock.advance(by: .seconds(8))

    await fulfillment(of: [timedOut], timeout: 2)
    fixture.stream.receive?(.transcript("Late transcript"))
    XCTAssertEqual(fixture.events.last, .ended(.failed(.transcriptionTimeout), stopCapture: false))
    XCTAssertEqual(fixture.stream.finishCount, 1)
    XCTAssertEqual(fixture.stream.cancelCount, 1)
  }

  // Advances one second, then waits until the capture watchdog has run its check and is
  // waiting for the next one. Returns false when the watchdog stops checking.
  private func advanceToNextWatchdogCheck(_ fixture: Fixture) async -> Bool {
    let scheduled = XCTestExpectation(description: "Watchdog scheduled its next check")
    fixture.clock.onNextSleep { scheduled.fulfill() }
    fixture.clock.advance(by: DictationTimeout.captureCheckInterval)
    guard await XCTWaiter().fulfillment(of: [scheduled], timeout: 2) == .completed else {
      XCTFail("The capture watchdog stopped checking")
      return false
    }
    return true
  }

  private func expect(_ event: DictationSession.Event, from fixture: Fixture) -> XCTestExpectation {
    let expected = expectation(description: "Expected dictation event")
    fixture.onEvent = { if $0 == event { expected.fulfill() } }
    return expected
  }

  @MainActor
  private final class Fixture {
    let model: SpeechModel
    let target = DictationSession.Target(document: UUID(), before: nil, selection: nil, after: nil)
    let stream = TestStream()
    let pcm = Data([1, 0])
    let clock = TestClock()
    var focusedTarget: DictationSession.Target?
    var connectionRates: [Int] = []
    var events: [DictationSession.Event] = []
    var onEvent: ((DictationSession.Event) -> Void)?

    init(provider: SpeechProvider = .elevenLabs) {
      model = SpeechSelection(provider: provider).model
      focusedTarget = target
    }

    func start() -> DictationSession {
      let timeline = DictationClock(clock)
      let session = DictationSession(
        target: target, model: model,
        options: VoiceSettings(defaults: nil).dictationOptions(for: model),
        apiKey: "fixture", simulate: true, tappedAt: timeline.now, clock: timeline,
        makeStream: { _, _, _, sampleRate, _, receive in
          self.connectionRates.append(sampleRate)
          self.stream.receive = receive
          return self.stream
        },
        currentTarget: { self.focusedTarget },
        receive: { _, event in
          self.events.append(event)
          self.onEvent?(event)
        })
      session.start()
      return session
    }

    func startListening() -> DictationSession {
      let session = start()
      session.acceptFormat(sampleRate: 16_000)
      session.appendAudio(pcm, peak: 0)
      return session
    }
  }

  @MainActor
  private final class TestStream: LiveSpeechStream {
    var receive: ((SpeechStreamEvent) -> Void)?
    var audio: [Data] = []
    var connectCount = 0
    var finishCount = 0
    var cancelCount = 0

    func connect() { connectCount += 1 }
    func append(_ audio: Data) { self.audio.append(audio) }
    func finish() { finishCount += 1 }
    func cancel() { cancelCount += 1 }
  }

  private final class TestClock: Clock {
    typealias Instant = ContinuousClock.Instant

    private struct Sleep {
      let deadline: Instant
      let continuation: CheckedContinuation<Void, any Error>
    }

    private struct State {
      var now = ContinuousClock.now
      var sleepers: [UUID: Sleep] = [:]
      var onNextSleep: (@Sendable () -> Void)?
    }

    private let state = Mutex(State())

    var now: Instant { state.withLock { $0.now } }
    var minimumResolution: Duration { .nanoseconds(1) }

    // Calls `body` once, when the next caller starts waiting for a future deadline.
    func onNextSleep(_ body: @escaping @Sendable () -> Void) {
      state.withLock { $0.onNextSleep = body }
    }

    func sleep(until deadline: Instant, tolerance: Duration?) async throws {
      let id = UUID()
      try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation {
          (continuation: CheckedContinuation<Void, any Error>) in
          let sleeping: (@Sendable () -> Void)? = state.withLock { state in
            if Task.isCancelled {
              continuation.resume(throwing: CancellationError())
            } else if state.now >= deadline {
              continuation.resume()
            } else {
              state.sleepers[id] = Sleep(deadline: deadline, continuation: continuation)
              return state.onNextSleep.take()
            }
            return nil
          }
          sleeping?()
        }
      } onCancel: {
        let sleep = state.withLock { $0.sleepers.removeValue(forKey: id) }
        sleep?.continuation.resume(throwing: CancellationError())
      }
    }

    func advance(by duration: Duration) {
      let ready = state.withLock { state in
        state.now = state.now.advanced(by: duration)
        let ready = state.sleepers.filter { $0.value.deadline <= state.now }
        for id in ready.keys { state.sleepers.removeValue(forKey: id) }
        return ready.values
      }
      for sleep in ready { sleep.continuation.resume() }
    }
  }
}
