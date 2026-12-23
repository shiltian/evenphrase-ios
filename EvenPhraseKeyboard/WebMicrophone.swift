import AVFAudio
import Foundation
import WebKit

@MainActor
final class WebMicrophone: NSObject, WKNavigationDelegate, WKUIDelegate {
  enum Event {
    case format(sampleRate: Int)
    case samples(Data, peak: Int)
    case drained
    case failed(DictationIssue)
  }

  private static let origin = URL(string: "https://capture.evenphrase.invalid/")!
  // WebKit derives microphone IDs from a salt in the page's data store. A persistent store keeps
  // the remembered iPhone microphone valid across keyboard launches. It holds nothing else.
  private static let dataStoreID = UUID(uuidString: "75D62216-2DB3-4F65-80F5-8C18CA087D6F")!
  // Wireless outputs play a cue after the graph renders it. Bounds how long the start cue's silence
  // lasts on a slow route.
  private static let maximumCueLatency: TimeInterval = 0.4
  // Gives the page the bundled cues before its own script runs.
  private static let cueScript: WKUserScript = {
    var cues: [String: String] = [:]
    for cue in DictationTone.allCases {
      if let url = cue.resourceURL, let data = try? Data(contentsOf: url) {
        cues[cue.name] = data.base64EncodedString()
      }
    }
    let json = (try? JSONSerialization.data(withJSONObject: cues)).flatMap {
      String(data: $0, encoding: .utf8)
    }
    return WKUserScript(
      source: "window.evenPhraseCues = \(json ?? "{}");", injectionTime: .atDocumentStart,
      forMainFrameOnly: true, in: .page)
  }()
  private let messageHandler = CaptureMessageHandler()
  private var activeSession: UUID?
  private var preferredSampleRate: Int?
  private var playsCues = false
  private var prefersPhoneMicrophone = false
  private var cueRouteObservation: Task<Void, Never>?
  private var pageReady = false
  private var pageFailed = false
  private var requestedStart = false
  private var stopping = false
  private let receive: (Event) -> Void
  let view: WKWebView

  init(receive: @escaping (Event) -> Void) {
    self.receive = receive

    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = WKWebsiteDataStore(forIdentifier: Self.dataStoreID)
    configuration.mediaTypesRequiringUserActionForPlayback = []
    configuration.userContentController.addUserScript(Self.cueScript)
    configuration.userContentController.add(messageHandler, name: "voiceCapture")
    view = WKWebView(frame: .zero, configuration: configuration)

    super.init()

    messageHandler.owner = self
    view.uiDelegate = self
    view.navigationDelegate = self
    view.isOpaque = false
    view.backgroundColor = .clear
    view.isUserInteractionEnabled = false
    view.accessibilityElementsHidden = true
    loadPage()
  }

  // Plays the cues through external audio when playsCues is set. With Bluetooth output,
  // prefersPhoneMicrophone records through the iPhone so the headphones stay out of call mode.
  func start(
    _ id: UUID, preferredSampleRate: Int?, playsCues: Bool, prefersPhoneMicrophone: Bool
  ) {
    guard activeSession == nil else { return }
    activeSession = id
    self.preferredSampleRate = preferredSampleRate
    self.playsCues = playsCues && DictationTone.routePlaysCues
    self.prefersPhoneMicrophone = prefersPhoneMicrophone
    cueRouteObservation?.cancel()
    cueRouteObservation = self.playsCues ? silenceCuesOnRouteChange(id) : nil
    requestedStart = false
    if pageFailed {
      loadPage()
    } else {
      startWhenReady()
    }
  }

  func stop(_ id: UUID, drain: Bool, playTone: Bool) async -> Bool {
    guard activeSession == id else { return view.microphoneCaptureState == .none }

    stopping = true
    var closed = view.microphoneCaptureState == .none
    defer {
      if activeSession == nil || activeSession == id {
        cueRouteObservation?.cancel()
        cueRouteObservation = nil
      }
    }
    if pageReady, requestedStart {
      let playTone = playTone && DictationTone.routePlaysCues
      if playTone, cueRouteObservation == nil {
        cueRouteObservation = silenceCuesOnRouteChange(id)
      }
      let result = try? await view.callAsyncJavaScript(
        "return await window.voiceCapture.stop(id, drain, playTone)",
        arguments: ["id": id.uuidString, "drain": drain, "playTone": playTone],
        in: nil,
        contentWorld: .page
      )
      guard activeSession == id else { return false }
      let stopped = result as? [String: Any]
      let tracksEnded = stopped?["tracksEnded"] as? Bool == true
      if drain, tracksEnded {
        for packet in stopped?["pending"] as? [String] ?? [] { receivePacket(packet) }
        receive(.drained)
      }
      let graphClosed = try? await view.callAsyncJavaScript(
        "return await window.voiceCapture.waitForClose(id)",
        arguments: ["id": id.uuidString],
        in: nil,
        contentWorld: .page
      )
      closed = tracksEnded && graphClosed as? Bool == true
    }
    guard activeSession == id else { return false }
    activeSession = nil
    requestedStart = false
    await view.setMicrophoneCaptureState(.none)
    stopping = false
    return closed
  }

  // A cue stops when the route moves to the iPhone, so it never plays through the speaker.
  private func silenceCuesOnRouteChange(_ id: UUID) -> Task<Void, Never> {
    Task { [weak self] in
      for await _ in NotificationCenter.default.notifications(
        named: AVAudioSession.routeChangeNotification)
      {
        guard let self, self.activeSession == id else { return }
        if !DictationTone.routePlaysCues {
          _ = try? await self.view.callAsyncJavaScript(
            "window.voiceCapture.silenceCues(id)",
            arguments: ["id": id.uuidString],
            in: nil,
            contentWorld: .page
          )
          return
        }
      }
    }
  }

  func invalidate() {
    cueRouteObservation?.cancel()
    cueRouteObservation = nil
    activeSession = nil
    messageHandler.owner = nil
    view.setMicrophoneCaptureState(.none, completionHandler: nil)
    view.stopLoading()
    view.loadHTMLString("", baseURL: Self.origin)
    view.removeFromSuperview()
  }

  private func loadPage() {
    pageReady = false
    pageFailed = false
    guard let url = Bundle.main.url(forResource: "Capture", withExtension: "html"),
      let html = try? String(contentsOf: url, encoding: .utf8)
    else {
      recordPageError()
      return
    }
    view.loadHTMLString(html, baseURL: Self.origin)
  }

  private func startWhenReady() {
    guard pageReady, !requestedStart, !stopping, let id = activeSession else { return }
    requestedStart = true
    let session = AVAudioSession.sharedInstance()
    let setup: [String: Any] = [
      "cues": playsCues,
      "cueLatency": min(max(session.outputLatency, 0), Self.maximumCueLatency),
      "input": [
        "phone": prefersPhoneMicrophone,
        "route": DictationTone.currentRoute.rawValue,
        "headphones": DictationTone.bluetoothOutputNames,
      ],
    ]
    view.callAsyncJavaScript(
      "await window.voiceCapture.start(id, sampleRate, watchdogMilliseconds, setup)",
      arguments: [
        "id": id.uuidString, "sampleRate": preferredSampleRate ?? 0,
        "watchdogMilliseconds": DictationTimeout.captureWatchdogMilliseconds,
        "setup": setup,
      ],
      in: nil,
      in: .page
    ) { [weak self] result in
      guard let self, self.activeSession == id else { return }
      if case .failure = result, !self.stopping {
        self.receive(.failed(.microphoneUnavailable))
      }
    }
  }

  func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async
    -> WKNavigationActionPolicy
  {
    guard let url = navigationAction.request.url, navigationAction.targetFrame?.isMainFrame == true
    else {
      return .cancel
    }
    return url == Self.origin || url.absoluteString == "about:blank" ? .allow : .cancel
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    pageReady = true
    startWhenReady()
  }

  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    recordPageError()
  }

  func webView(
    _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
    withError error: Error
  ) {
    recordPageError()
  }

  private func recordPageError() {
    pageReady = false
    pageFailed = true
    if activeSession != nil, !stopping {
      receive(.failed(.microphoneUnavailable))
    }
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    recordPageError()
  }

  func webView(
    _ webView: WKWebView,
    decideMediaCapturePermissionsFor origin: WKSecurityOrigin,
    initiatedBy frame: WKFrameInfo,
    type: WKMediaCaptureType
  ) async -> WKPermissionDecision {
    guard activeSession != nil, !stopping, view.window != nil, frame.isMainFrame,
      type == .microphone, Self.isCaptureOrigin(origin)
    else {
      return .deny
    }
    return .grant
  }

  fileprivate func handleMessage(_ message: WKScriptMessage) {
    guard message.name == "voiceCapture", message.frameInfo.isMainFrame,
      Self.isCaptureOrigin(message.frameInfo.securityOrigin),
      let body = message.body as? [String: Any],
      let id = activeSession, body["id"] as? String == id.uuidString,
      let kind = body["kind"] as? String
    else { return }

    switch kind {
    case "format":
      guard let sampleRate = body["sampleRate"] as? Int,
        (8_000...192_000).contains(sampleRate)
      else {
        receive(.failed(.unsupportedMicrophoneFormat))
        return
      }
      receive(.format(sampleRate: sampleRate))
    case "error":
      switch body["error"] as? String {
      case "NotAllowedError": receive(.failed(.microphonePermission))
      case "CaptureInterrupted": receive(.failed(.microphoneInterrupted))
      default:
        receive(.failed(.microphoneUnavailable))
      }
    case "pcm":
      if let encoded = body["encoded"] as? String { receivePacket(encoded) }
    default:
      break
    }
  }

  private func receivePacket(_ encoded: String) {
    guard encoded.utf8.count <= 60_000, let data = Data(base64Encoded: encoded),
      !data.isEmpty, data.count.isMultiple(of: MemoryLayout<Int16>.size)
    else { return }
    let peak = data.withUnsafeBytes { samples in
      stride(from: 0, to: samples.count, by: MemoryLayout<Int16>.size).reduce(0) { peak, offset in
        let sample = samples.loadUnaligned(fromByteOffset: offset, as: Int16.self)
        return max(peak, abs(Int(Int16(littleEndian: sample))))
      }
    }
    receive(.samples(data, peak: peak))
  }

  private static func isCaptureOrigin(_ origin: WKSecurityOrigin) -> Bool {
    origin.protocol == "https" && origin.host == Self.origin.host
      && (origin.port == 0 || origin.port == 443)
  }
}

@MainActor
private final class CaptureMessageHandler: NSObject, WKScriptMessageHandler {
  weak var owner: WebMicrophone?

  func userContentController(
    _ userContentController: WKUserContentController, didReceive message: WKScriptMessage
  ) {
    owner?.handleMessage(message)
  }
}
