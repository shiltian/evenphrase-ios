import Foundation
import OSLog

enum DictationTimeout {
  private static let recordingSeconds = 120
  static let recording = Duration.seconds(recordingSeconds)
  // Keep a capture-side watchdog in case Swift can no longer drive the page.
  static let captureWatchdogMilliseconds = (recordingSeconds + 5) * 1_000
  static let captureCheckInterval = Duration.seconds(1)
  static let microphoneStartup = Duration.seconds(6)
  static let microphoneInterruption = Duration.seconds(2)
  static let microphoneClose = Duration.seconds(3)
  static let transcription = Duration.seconds(8)
  // Covers the transcription wait after the host app leaves the foreground.
  static let backgroundFinish = DispatchTimeInterval.seconds(10)
  static let transport: TimeInterval = 140
}

// Records dictation steps and failure kinds for diagnosing device behavior. Never log transcripts,
// host text, keys, or audio.
enum DictationLog {
  static let lifecycle = Logger(
    subsystem: "me.tianshilei.evenphrase.keyboard", category: "DictationLifecycle")
}

struct DictationClock: Sendable {
  private let elapsed: @Sendable () -> Duration
  private let waitUntil: @Sendable (Duration) async throws -> Void

  static let continuous = DictationClock(ContinuousClock())

  // Express instants as durations from a common origin so the session can use any Clock.
  init<C: Clock>(_ clock: C) where C.Duration == Duration {
    let origin = clock.now
    elapsed = { origin.duration(to: clock.now) }
    waitUntil = { try await clock.sleep(until: origin.advanced(by: $0), tolerance: nil) }
  }

  var now: Duration { elapsed() }

  func sleep(until deadline: Duration) async throws {
    try await waitUntil(deadline)
  }
}

@MainActor
final class DictationSession {
  struct Target: Equatable {
    let document: UUID
    let before: String?
    let selection: String?
    let after: String?

    func hasSameText(as other: Target) -> Bool {
      before == other.before && selection == other.selection && after == other.after
    }
  }

  enum Event: Equatable {
    case listening
    case elapsedSeconds(Int)
    case audioLevel(Float)
    case preview(String)
    case finishing
    case ended(Outcome, stopCapture: Bool)
  }

  enum Outcome: Equatable {
    case cancelled
    case failed(DictationIssue)
    case transcript(String)
  }

  typealias StreamFactory =
    @MainActor (
      SpeechModel, String, DictationOptions, Int, Bool, @escaping (SpeechStreamEvent) -> Void
    ) throws -> any LiveSpeechStream

  private enum State {
    case starting, listening, draining, waitingForTranscript, ended
  }

  private static let timingLog = Logger(
    subsystem: "me.tianshilei.evenphrase.keyboard", category: "DictationTiming")

  let id = UUID()
  private(set) var target: Target
  private let model: SpeechModel
  private let options: DictationOptions
  private let simulate: Bool
  private let tappedAt: Duration
  private let clock: DictationClock
  private let makeStream: StreamFactory
  private var currentTarget: () -> Target?
  private var receive: (DictationSession, Event) -> Void
  private var state = State.starting
  private var apiKey: String?
  private var stream: (any LiveSpeechStream)?
  private var sampleRate: Int?
  private var frameCount = 0
  private var lastFrameAt: Duration?
  private var displayedRecordingSecond: Int?
  private var sendingAudio = false
  private var receivedPreview = false
  private var stoppedAt: Duration?
  private var deadline: Task<Void, Never>?
  private(set) var holdsTranscript = false
  private var heldTranscript: String?
  private var backgroundFinish: BackgroundFinish?

  init(
    target: Target, model: SpeechModel, options: DictationOptions, apiKey: String, simulate: Bool,
    tappedAt: Duration, clock: DictationClock,
    makeStream: @escaping StreamFactory = SpeechStreamFactory.make,
    currentTarget: @escaping () -> Target?, receive: @escaping (DictationSession, Event) -> Void
  ) {
    self.target = target
    self.model = model
    self.options = options
    self.apiKey = apiKey
    self.simulate = simulate
    self.tappedAt = tappedAt
    self.clock = clock
    self.makeStream = makeStream
    self.currentTarget = currentTarget
    self.receive = receive
  }

  func start() {
    guard state == .starting, deadline == nil else { return }
    if let rate = model.preferredSampleRate, stream == nil { connect(at: rate) }
    guard state == .starting else { return }

    let firstCheck = clock.now + DictationTimeout.captureCheckInterval
    deadline = Task { [weak self, clock] in
      do {
        var nextCheck = firstCheck
        while !Task.isCancelled {
          try await clock.sleep(until: nextCheck)
          guard !Task.isCancelled, let self, self.state == .starting || self.state == .listening
          else { return }
          self.checkCaptureDeadline()
          nextCheck = clock.now + DictationTimeout.captureCheckInterval
        }
      } catch {}
    }
  }

  func acceptFormat(sampleRate: Int) {
    guard state == .starting, self.sampleRate == nil else { return }
    if let expectedRate = model.preferredSampleRate, sampleRate != expectedRate {
      cancel(.unsupportedMicrophoneFormat)
      return
    }
    self.sampleRate = sampleRate
    if stream == nil { connect(at: sampleRate) }
  }

  func appendAudio(_ audio: Data, peak: Int) {
    guard let sampleRate, let stream, !audio.isEmpty,
      state == .starting || state == .listening || state == .draining
    else { return }

    frameCount += audio.count / MemoryLayout<Int16>.size
    let now = clock.now
    lastFrameAt = now
    if state == .starting {
      state = .listening
      let elapsed = now - tappedAt
      Self.timingLog.debug("Tap to first PCM: \(elapsed.description, privacy: .public)")
      receive(self, .listening)
    }
    if state == .listening {
      showElapsedTime(sampleRate: sampleRate)
      receive(self, .audioLevel(min(1, Float(peak) / 16_384)))
    }
    stream.append(audio)
  }

  func checkTarget() {
    if !holdsTranscript, currentTarget() != target { discard() }
  }

  // Ends the session after typing, editing, or a field change. Once listening has started, the
  // user is told that the speech will not be inserted.
  func discard() {
    cancel(state == .starting ? nil : .dictationDiscarded)
  }

  func stop() {
    if state == .starting {
      cancel()
      return
    }
    guard state == .listening else { return }
    DictationLog.lifecycle.notice("Stop")
    state = .draining
    let now = clock.now
    stoppedAt = now
    let transcriptionDeadline = now + DictationTimeout.transcription
    deadline?.cancel()
    deadline = Task { [weak self, clock] in
      do {
        try await clock.sleep(until: transcriptionDeadline)
        if !Task.isCancelled { self?.cancel(.transcriptionTimeout) }
      } catch {}
    }
    receive(self, .finishing)
  }

  // Keeps a stopped session's transcript while the host app is inactive and the keyboard may be
  // hidden. The field check and insertion wait for `releaseTranscript()`.
  func holdTranscript() {
    guard state == .draining || state == .waitingForTranscript, !holdsTranscript else { return }
    holdsTranscript = true
    backgroundFinish = BackgroundFinish()
    DictationLog.lifecycle.notice(
      "Holding the transcript in \(String(describing: self.state), privacy: .public)")
  }

  func releaseTranscript() {
    guard holdsTranscript else { return }
    holdsTranscript = false
    backgroundFinish?.end()
    backgroundFinish = nil
    // iOS gives the field a new document identifier when the host returns, so only the text
    // around the cursor can confirm that it is still the original field.
    let current = currentTarget()
    DictationLog.lifecycle.notice(
      "Released; field found: \(current != nil, privacy: .public), same text: \(current?.hasSameText(as: self.target) == true, privacy: .public), transcript held: \(self.heldTranscript != nil, privacy: .public)"
    )
    guard let current, current.hasSameText(as: target) else {
      discard()
      return
    }
    target = current
    if let text = heldTranscript {
      heldTranscript = nil
      deliver(text)
    }
  }

  // Routes a held session to the keyboard controller that iOS shows when the host returns.
  func attach(
    currentTarget: @escaping () -> Target?, receive: @escaping (DictationSession, Event) -> Void
  ) {
    self.currentTarget = currentTarget
    self.receive = receive
  }

  func microphoneDrained() {
    guard state == .draining else { return }
    DictationLog.lifecycle.notice("Capture drained")
    state = .waitingForTranscript
    stream?.finish()
  }

  func microphoneDidStop() {
    if state == .draining {
      cancel(.microphoneDidNotStop)
    }
  }

  func cancel(_ issue: DictationIssue? = nil) {
    end(issue.map(Outcome.failed) ?? .cancelled)
  }

  func didInsertTranscript() {
    guard let stoppedAt else { return }
    let elapsed = clock.now - stoppedAt
    Self.timingLog.debug("Stop to insertion: \(elapsed.description, privacy: .public)")
  }

  private func connect(at sampleRate: Int) {
    guard let apiKey else { return }
    self.apiKey = nil
    do {
      let stream = try makeStream(model, apiKey, options, sampleRate, simulate) {
        [weak self] event in
        self?.receiveSpeech(event)
      }
      self.stream = stream
      stream.connect()
    } catch {
      cancel(error as? DictationIssue ?? .transcriptionFailed(model.provider))
    }
  }

  private func checkCaptureDeadline() {
    let now = clock.now
    if let lastFrameAt {
      if now - lastFrameAt >= DictationTimeout.microphoneInterruption {
        cancel(.microphoneInterrupted)
        return
      }
    } else if now - tappedAt >= DictationTimeout.microphoneStartup {
      cancel(.microphoneDidNotStart)
      return
    }
    if now - tappedAt >= DictationTimeout.recording { stop() }
  }

  private func showElapsedTime(sampleRate: Int) {
    guard sendingAudio else { return }
    let seconds = frameCount / sampleRate
    guard displayedRecordingSecond != seconds else { return }
    displayedRecordingSecond = seconds
    receive(self, .elapsedSeconds(seconds))
  }

  private func receiveSpeech(_ event: SpeechStreamEvent) {
    guard state != .ended else { return }
    switch event {
    case .sendingAudio:
      sendingAudio = true
      let elapsed = clock.now - tappedAt
      Self.timingLog.debug("Tap to first audio sent: \(elapsed.description, privacy: .public)")
      if state == .listening, let sampleRate { showElapsedTime(sampleRate: sampleRate) }
    case .preview(let text):
      guard state == .listening, options.livePreview, currentTarget() == target else { return }
      let preview = text.trimmingCharacters(in: .whitespacesAndNewlines)
      if !receivedPreview, !preview.isEmpty {
        receivedPreview = true
        let elapsed = clock.now - tappedAt
        Self.timingLog.debug("Tap to first partial: \(elapsed.description, privacy: .public)")
      }
      receive(self, .preview(preview))
    case .transcript(let text):
      guard state == .waitingForTranscript, heldTranscript == nil else { return }
      if holdsTranscript {
        DictationLog.lifecycle.notice("Transcript arrived while held")
        heldTranscript = text
        deadline?.cancel()
        deadline = nil
      } else {
        deliver(text)
      }
    case .failed(let issue):
      cancel(issue)
    }
  }

  private func deliver(_ text: String) {
    guard currentTarget() == target else {
      discard()
      return
    }
    if text.isEmpty {
      cancel(.noSpeech)
    } else {
      end(.transcript(text))
    }
  }

  private func end(_ outcome: Outcome) {
    guard state != .ended else { return }
    let stopCapture = state == .starting || state == .listening
    DictationLog.lifecycle.notice(
      "Ended with \(outcome.logName, privacy: .public) from \(String(describing: self.state), privacy: .public)"
    )
    state = .ended
    deadline?.cancel()
    deadline = nil
    holdsTranscript = false
    heldTranscript = nil
    backgroundFinish?.end()
    backgroundFinish = nil
    apiKey = nil
    stream?.cancel()
    stream = nil
    receive(self, .ended(outcome, stopCapture: stopCapture))
  }
}

// Asks iOS for time to finish a stopped dictation's provider request after the host app leaves
// the foreground. The time ends with the session, at the timeout, or when iOS reclaims it.
private final class BackgroundFinish: Sendable {
  private let finished = DispatchSemaphore(value: 0)

  init() {
    ProcessInfo.processInfo.performExpiringActivity(withReason: "Finish dictation") {
      [finished] expired in
      if expired {
        DictationLog.lifecycle.notice("Background time expired")
        finished.signal()
      } else {
        _ = finished.wait(timeout: .now() + DictationTimeout.backgroundFinish)
      }
    }
  }

  func end() {
    finished.signal()
  }
}

extension DictationSession.Outcome {
  // Names the outcome without its transcript.
  fileprivate var logName: String {
    switch self {
    case .cancelled: "cancelled"
    case .failed(let issue): "failed(\(issue))"
    case .transcript: "transcript"
    }
  }
}
