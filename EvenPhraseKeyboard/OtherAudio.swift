import AVFAudio
import OSLog

// Pauses other apps' audio, such as music, for dictation and lets it resume afterwards. iOS resumes
// paused audio only when the session that paused it deactivates with notifyOthersOnDeactivation.
// WebKit's capture session never does that, so the keyboard's own session pauses other audio
// before capture and releases it once capture ends.
@MainActor
final class OtherAudio {
  static let shared = OtherAudio()

  private var paused = false
  private var resumeRequested = false
  private var interrupted = false
  private var observation: Task<Void, Never>?

  private init() {
    observation = Task { [weak self] in
      let center = NotificationCenter.default
      for await note in center.notifications(named: AVAudioSession.interruptionNotification) {
        let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
        self?.interruption(type)
      }
    }
  }

  // Call before capture starts, so iOS records the keyboard as the session that paused other audio.
  func pause() {
    resumeRequested = false
    guard !paused else { return }
    do {
      try AVAudioSession.sharedInstance().setActive(true)
      paused = true
      DictationLog.lifecycle.notice("Paused other audio")
    } catch {
      logFailure(error, action: "pause")
    }
  }

  // WebKit's capture interrupts the keyboard's session, and a release resumes other audio only
  // after that interruption ends. Waits for the end, with a fallback if iOS never reports it.
  func resumeAfterCapture() {
    guard paused else { return }
    resumeRequested = true
    guard interrupted else {
      resume()
      return
    }
    Task { [weak self] in
      try? await Task.sleep(for: .seconds(1))
      self?.resume()
    }
  }

  // Call when the keyboard hides, because iOS may suspend it before capture reports its end.
  func resumeNow() {
    guard paused else { return }
    resumeRequested = true
    resume()
  }

  private func interruption(_ type: UInt?) {
    DictationLog.lifecycle.notice(
      "Audio session interruption \(type.map(String.init) ?? "unknown", privacy: .public)")
    switch type {
    case AVAudioSession.InterruptionType.began.rawValue:
      interrupted = true
    case AVAudioSession.InterruptionType.ended.rawValue:
      interrupted = false
      resume()
    default:
      break
    }
  }

  private func resume() {
    guard resumeRequested, paused else { return }
    resumeRequested = false
    paused = false
    let session = AVAudioSession.sharedInstance()
    do {
      // An interrupted session must be active again for its release to notify other apps.
      try session.setActive(true)
      try session.setActive(false, options: .notifyOthersOnDeactivation)
      DictationLog.lifecycle.notice("Resumed other audio")
    } catch {
      logFailure(error, action: "resume")
    }
  }

  private func logFailure(_ error: any Error, action: String) {
    let failure = error as NSError
    DictationLog.lifecycle.notice(
      "Couldn't \(action, privacy: .public) other audio: \(failure.domain, privacy: .public) \(failure.code, privacy: .public)"
    )
  }
}
