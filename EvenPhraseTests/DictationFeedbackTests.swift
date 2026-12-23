import AVFAudio
import XCTest

final class DictationFeedbackTests: XCTestCase {
  func testExternalOutputsPlayCues() {
    let ports: [AVAudioSession.Port] = [
      .headphones, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .carAudio, .usbAudio, .lineOut,
      .HDMI, .displayPort,
    ]
    for port in ports {
      XCTAssertTrue(DictationTone.playsCues(on: [port]), port.rawValue)
    }
    XCTAssertTrue(DictationTone.playsCues(on: [.bluetoothA2DP, .bluetoothLE]))
  }

  func testTheIPhoneAirPlayAndMissingOutputsUseHaptics() {
    XCTAssertFalse(DictationTone.playsCues(on: []))
    for port: AVAudioSession.Port in [.builtInSpeaker, .builtInReceiver, .airPlay] {
      XCTAssertFalse(DictationTone.playsCues(on: [port]), port.rawValue)
    }
  }

  func testCuesNeverPlayWhileTheIPhoneSpeakerSharesTheRoute() {
    XCTAssertFalse(DictationTone.playsCues(on: [.headphones, .builtInSpeaker]))
    XCTAssertFalse(DictationTone.playsCues(on: [.carAudio, .builtInSpeaker]))
  }

  func testOnlyBluetoothOutputsCountAsTheBluetoothRoute() {
    for port: AVAudioSession.Port in [.bluetoothA2DP, .bluetoothHFP, .bluetoothLE] {
      XCTAssertEqual(DictationTone.route([port]), .bluetooth, port.rawValue)
    }
    XCTAssertEqual(DictationTone.route([.bluetoothA2DP, .bluetoothLE]), .bluetooth)
  }

  func testThePhoneRouteMeansTheBuiltInSpeakerOrReceiver() {
    XCTAssertEqual(DictationTone.route([.builtInSpeaker]), .phone)
    XCTAssertEqual(DictationTone.route([.builtInReceiver]), .phone)
  }

  // CarPlay records with the car's microphone, so Use iPhone Microphone leaves it alone.
  func testWiredMixedAndMissingRoutesAreNeitherPhoneNorBluetooth() {
    let routes: [[AVAudioSession.Port]] = [
      [], [.headphones], [.carAudio], [.airPlay], [.bluetoothA2DP, .builtInSpeaker],
    ]
    for outputs in routes {
      XCTAssertEqual(DictationTone.route(outputs), .other, "\(outputs.map(\.rawValue))")
    }
  }
}
