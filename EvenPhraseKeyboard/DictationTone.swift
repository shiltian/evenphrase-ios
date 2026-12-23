import AVFAudio

// The cues EvenPhrase plays through external audio when dictation starts and stops, and the audio
// routes that decide whether they play and which microphone records.
enum DictationTone: String, CaseIterable {
  case start = "DictationStart"
  case stop = "DictationStop"

  enum Route: String {
    case phone, bluetooth, other
  }

  // The cue's name in the capture page.
  var name: String {
    switch self {
    case .start: "start"
    case .stop: "stop"
    }
  }

  var resourceURL: URL? { Bundle.main.url(forResource: rawValue, withExtension: "wav") }

  // A haptic confirms dictation when the iPhone itself plays the sound. Any other output, such as
  // headphones, a speaker, or a car, plays a cue instead. AirPlay keeps the haptic because it
  // buffers audio, so a cue could arrive late enough to be recorded.
  static func playsCues(on outputs: [AVAudioSession.Port]) -> Bool {
    guard !outputs.isEmpty else { return false }
    return outputs.allSatisfy { port in
      port != .builtInSpeaker && port != .builtInReceiver && port != .airPlay
    }
  }

  static func route(_ outputs: [AVAudioSession.Port]) -> Route {
    guard !outputs.isEmpty else { return .other }
    if outputs.allSatisfy(isBluetooth) { return .bluetooth }
    if outputs.allSatisfy({ $0 == .builtInSpeaker || $0 == .builtInReceiver }) { return .phone }
    return .other
  }

  static var routePlaysCues: Bool { playsCues(on: currentOutputs.map(\.portType)) }

  static var currentRoute: Route { route(currentOutputs.map(\.portType)) }

  // Bluetooth headphones name their microphone after themselves.
  static var bluetoothOutputNames: [String] {
    currentOutputs.filter { isBluetooth($0.portType) }.map(\.portName)
  }

  private static func isBluetooth(_ port: AVAudioSession.Port) -> Bool {
    port == .bluetoothA2DP || port == .bluetoothHFP || port == .bluetoothLE
  }

  private static var currentOutputs: [AVAudioSessionPortDescription] {
    AVAudioSession.sharedInstance().currentRoute.outputs
  }
}
