import KeyboardKit
import OSLog
import SwiftUI
import UIKit

@MainActor
final class KeyboardViewController: KeyboardInputViewController {
  private let toolbar = DictationToolbar()
  private let settings = VoiceSettings()
  private lazy var dictationHaptic = UIImpactFeedbackGenerator(style: .medium, view: view)
  private var visible = false
  private var wasOnNumberPad = false
  private var microphone: WebMicrophone?
  private var dictation: DictationSession?
  private var audioSessionID: UUID?
  private var microphoneCloseDeadline: Task<Void, Never>?
  private var notice: DictationIssue?
  private var recordingEnds: Duration?
  private var hostObservations: [Task<Void, Never>] = []
  private var hostActive = true

  // iOS can show a new keyboard controller when the host app returns. A dictation that is still
  // finishing waits here for whichever controller appears next.
  private static var parkedDictation: DictationSession?
  private static var parkedIssue: DictationIssue?

  deinit {
    for observation in hostObservations { observation.cancel() }
  }

  override func viewWillSetupKeyboardKit() {
    setupKeyboardKit(for: KeyboardApp(name: "EvenPhrase", locales: [Locale(identifier: "en_US")])) {
      [weak self] _ in
      guard let self else { return }
      self.services.actionHandler = TypingActions(controller: self)
      self.state.keyboardSettings.spacebarLongPressBehavior = .moveInputCursor
    }
  }

  override func viewWillSetupKeyboardView() {
    setupKeyboardView { [toolbar] controller in
      EvenPhraseKeyboardView(
        context: controller.state.keyboardContext,
        document: controller.state.controllerContext,
        services: controller.services,
        toolbar: toolbar
      )
    }
  }

  override var isAutocompleteEnabled: Bool { false }

  override func viewDidLoad() {
    super.viewDidLoad()
    toolbar.onMicrophoneTap = { [weak self] in self?.micTapped() }
    toolbar.onCancel = { [weak self] in self?.endDictation() }
    toolbar.onLanguageChange = { [weak self] language, model in
      self?.changeLanguage(language, for: model)
    }
    observeHost()
  }

  override func viewWillAppear(_ animated: Bool) {
    applyKeyboardPreferences()
    super.viewWillAppear(animated)
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    // iOS hides its own dictation key only when this is set after the keyboard appears. Set in
    // viewDidLoad, the system mic stayed visible on iPhone. The simulator shows it either way.
    hasDictationKey = true
    visible = true
    wasOnNumberPad = !supportsDictation
    DictationLog.lifecycle.notice(
      "Keyboard \(self.logID, privacy: .public) appeared; parked dictation: \(Self.parkedDictation != nil, privacy: .public), parked issue: \(Self.parkedIssue.map { "\($0)" } ?? "none", privacy: .public), host active: \(self.hostActive, privacy: .public)"
    )
    if let issue = Self.parkedIssue {
      notice = issue
      Self.parkedIssue = nil
    }
    if let parked = Self.parkedDictation {
      Self.parkedDictation = nil
      adopt(parked)
    }
    showIdle()
    releaseHeldTranscript()
  }

  private func observeHost() {
    let center = NotificationCenter.default
    hostObservations = [
      Task { [weak self] in
        for await _ in center.notifications(named: .NSExtensionHostWillResignActive) {
          guard let self else { return }
          self.hostWillResignActive()
        }
      },
      Task { [weak self] in
        for await _ in center.notifications(named: .NSExtensionHostDidBecomeActive) {
          guard let self else { return }
          DictationLog.lifecycle.notice(
            "Keyboard \(self.logID, privacy: .public) saw the host become active")
          self.hostActive = true
          self.releaseHeldTranscript()
        }
      },
    ]
  }

  // Locking, switching apps, or opening a system overlay ends capture like Stop. iOS can hide the
  // keyboard before the provider answers, so the transcript waits for the host to return.
  private func hostWillResignActive() {
    hostActive = false
    DictationLog.lifecycle.notice(
      "Keyboard \(self.logID, privacy: .public) saw the host resign active; dictating: \(self.dictation != nil, privacy: .public)"
    )
    guard let dictation else { return }
    dictation.stop()
    dictation.holdTranscript()
  }

  // Keeps a held dictation running after this keyboard hides. A failure while parked is shown by
  // the next keyboard.
  private func park(_ session: DictationSession) {
    dictation = nil
    Self.parkedDictation = session
    session.attach(
      currentTarget: { nil },
      receive: { session, event in
        guard case .ended(let outcome, _) = event, Self.parkedDictation === session else { return }
        Self.parkedDictation = nil
        if case .failed(let issue) = outcome { Self.parkedIssue = issue }
      })
  }

  private func adopt(_ session: DictationSession) {
    dictation = session
    session.attach(
      currentTarget: { [weak self] in self?.insertionTarget },
      receive: { [weak self] session, event in self?.receive(event, from: session) })
    showFinishing()
  }

  // Tells keyboard controllers apart in logs.
  private var logID: String {
    String(UInt(bitPattern: ObjectIdentifier(self).hashValue) & 0xFFFF, radix: 16)
  }

  private func releaseHeldTranscript() {
    guard visible, hostActive else { return }
    dictation?.releaseTranscript()
  }

  override func setPreferredKeyboardCase() {
    if state.keyboardSettings.isAutocapitalizationEnabled {
      super.setPreferredKeyboardCase()
    } else if state.keyboardContext.keyboardCase == .uppercased {
      // KeyboardKit can choose an initial capital even when automatic casing is disabled.
      setKeyboardCase(.lowercased)
    }
  }

  private func applyKeyboardPreferences() {
    let keyboard = state.keyboardSettings
    let capitalization = settings.isEnabled(.autoCapitalization)
    let capsLock = settings.isEnabled(.capsLock)
    let periodShortcut = settings.isEnabled(.periodShortcut)
    let characterPreview = settings.isEnabled(.characterPreview)
    if keyboard.isAutocapitalizationEnabled != capitalization {
      keyboard.isAutocapitalizationEnabled = capitalization
    }
    if keyboard.isCapsLockShortcutEnabled != capsLock {
      keyboard.isCapsLockShortcutEnabled = capsLock
    }
    if keyboard.isPeriodShortcutEnabled != periodShortcut {
      keyboard.isPeriodShortcutEnabled = periodShortcut
    }
    if keyboard.isCharacterPreviewEnabled != characterPreview {
      keyboard.isCharacterPreviewEnabled = characterPreview
    }

    if !capsLock && state.keyboardContext.keyboardCase == .capsLocked {
      setKeyboardCase(.lowercased)
    }
    setPreferredKeyboardCase()

    let feedback = state.feedbackSettings
    let sounds = settings.isEnabled(.keySounds)
    let haptics = settings.isEnabled(.keyHaptics)
    if feedback.isAudioFeedbackEnabled != sounds { feedback.isAudioFeedbackEnabled = sounds }
    if feedback.isHapticFeedbackEnabled != haptics { feedback.isHapticFeedbackEnabled = haptics }
    toolbar.showsAudioLevel = settings.isEnabled(.audioLevel)
  }

  // Confirms that the microphone started or stopped on the speaker route. Tap Haptics covers key
  // presses only, so this plays whatever that setting is. iOS still applies its own haptic settings.
  private func playDictationHaptic() {
    dictationHaptic.impactOccurred()
  }

  override func viewWillDisappear(_ animated: Bool) {
    visible = false
    DictationLog.lifecycle.notice(
      "Keyboard \(self.logID, privacy: .public) hiding; dictating: \(self.dictation != nil, privacy: .public), holding: \(self.dictation?.holdsTranscript == true, privacy: .public)"
    )
    // A notice goes stale once the keyboard hides. iOS can show the keyboard again without hiding
    // it first, as after an unlock, and that must not erase a dictation's result.
    notice = nil
    if let dictation, dictation.holdsTranscript {
      park(dictation)
    } else {
      endDictation()
    }
    if let audioSessionID { OtherAudio.shared.resumeNow(for: audioSessionID) }
    audioSessionID = nil
    super.viewWillDisappear(animated)
  }

  override func textDidChange(_ textInput: (any UITextInput)?) {
    super.textDidChange(textInput)
    inputTargetDidChange()
  }

  override func selectionDidChange(_ textInput: (any UITextInput)?) {
    super.selectionDidChange(textInput)
    inputTargetDidChange()
  }

  private func inputTargetDidChange() {
    guard visible else { return }
    let onNumberPad = !supportsDictation
    let movedToText = wasOnNumberPad && !onNumberPad
    wasOnNumberPad = onNumberPad
    dictation?.checkTarget()
    if movedToText, microphone == nil { showIdle() }
  }

  private var insertionTarget: DictationSession.Target? {
    guard visible, hasFullAccess, supportsDictation else { return nil }
    let proxy = textDocumentProxy
    guard let document = EvenPhraseDocumentIdentifier(proxy) as UUID? else { return nil }
    return DictationSession.Target(
      document: document,
      before: proxy.documentContextBeforeInput,
      selection: proxy.selectedText,
      after: proxy.documentContextAfterInput
    )
  }

  private var supportsDictation: Bool {
    textDocumentProxy.keyboardType?.isNumberPad != true
  }

  private func showIdle() {
    guard visible, dictation == nil else { return }
    let model = settings.speechSelection.model
    var setupIssue: DictationIssue?
    if !hasFullAccess {
      setupIssue = .fullAccess
    } else if case .failure(let issue) = readAPIKey(for: model.provider) {
      setupIssue = issue
    }
    let mayRetryKey = setupIssue == .keyUnavailable
    let enabled = (setupIssue == nil || mayRetryKey) && microphoneCloseDeadline == nil
    let issue = setupIssue ?? notice
    toolbar.phase = .idle
    toolbar.microphoneEnabled = enabled
    toolbar.issue = issue
    toolbar.preview = nil
    toolbar.audioLevels.removeAll()
    toolbar.elapsedSeconds = nil
    toolbar.remainingSeconds = nil
    toolbar.languages =
      hasFullAccess ? .init(model: model, preferred: settings.preferredLanguages) : nil
    if enabled, setupIssue == nil, supportsDictation, microphone == nil { prepareMicrophone() }
  }

  private func readAPIKey(for provider: SpeechProvider) -> Result<String, DictationIssue> {
    do {
      guard let key = try settings.apiKey(for: provider) else {
        return .failure(.missingKey(provider))
      }
      return .success(key)
    } catch {
      return .failure(.keyUnavailable)
    }
  }

  private func changeLanguage(_ language: SpeechLanguage?, for model: SpeechModel) {
    guard hasFullAccess, settings.speechSelection.model == model else { return }
    do {
      if let language {
        try settings.toggleLanguage(language)
      } else {
        try settings.setLanguages([])
      }
      notice = nil
    } catch {
      notice = .languageSaveFailed
    }
    showIdle()
  }

  private func prepareMicrophone() {
    let microphone = WebMicrophone { [weak self] event in self?.capture(event) }
    self.microphone = microphone
    let captureView = microphone.view
    captureView.translatesAutoresizingMaskIntoConstraints = false
    // Attach the local capture page to give WebKit an active view.
    view.insertSubview(captureView, at: 0)
    NSLayoutConstraint.activate([
      captureView.topAnchor.constraint(equalTo: view.topAnchor),
      captureView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      captureView.widthAnchor.constraint(equalToConstant: 4),
      captureView.heightAnchor.constraint(equalToConstant: 4),
    ])
  }

  private func micTapped() {
    guard supportsDictation else {
      endDictation()
      return
    }
    if let dictation {
      dictation.stop()
      return
    }
    guard visible, hostActive, hasFullAccess, microphoneCloseDeadline == nil else { return }
    let clock = DictationClock.continuous
    let tappedAt = clock.now
    let model = settings.speechSelection.model
    guard let target = insertionTarget,
      case .success(let apiKey) = readAPIKey(for: model.provider)
    else {
      showIdle()
      return
    }
    if microphone == nil { prepareMicrophone() }

    let session = DictationSession(
      target: target, model: model, options: settings.dictationOptions(for: model),
      apiKey: apiKey, simulate: settings.usesSimulatedSpeech, tappedAt: tappedAt, clock: clock,
      currentTarget: { [weak self] in self?.insertionTarget },
      receive: { [weak self] session, event in self?.receive(event, from: session) })
    dictation = session
    audioSessionID = session.id
    notice = nil
    recordingEnds = tappedAt + DictationTimeout.recording
    toolbar.phase = .starting
    toolbar.issue = nil
    OtherAudio.shared.pause(for: session.id)
    session.start()
    guard dictation === session else { return }
    // External audio plays the start cue once the microphone is live. The iPhone's own speaker gets
    // a haptic before capture, so the vibration stays out of the recording.
    let cues = DictationTone.routePlaysCues
    if !cues { playDictationHaptic() }
    microphone?.start(
      session.id, preferredSampleRate: model.preferredSampleRate,
      playsCues: cues && settings.isEnabled(.dictationSounds),
      prefersPhoneMicrophone: settings.isEnabled(.phoneMicrophone))
  }

  private func capture(_ event: WebMicrophone.Event) {
    guard let dictation else { return }
    guard visible, hasFullAccess else {
      dictation.cancel()
      return
    }
    switch event {
    case .format(let sampleRate):
      dictation.acceptFormat(sampleRate: sampleRate)
    case .samples(let audio, let peak):
      dictation.appendAudio(audio, peak: peak)
    case .drained:
      dictation.microphoneDrained()
    case .failed(let issue):
      dictation.cancel(issue)
    }
  }

  private func receive(_ event: DictationSession.Event, from session: DictationSession) {
    guard dictation === session else { return }
    switch event {
    case .listening:
      toolbar.phase = .listening
    case .elapsedSeconds(let seconds):
      toolbar.elapsedSeconds = seconds
      toolbar.remainingSeconds = remainingRecordingSeconds
    case .audioLevel(let level):
      if toolbar.showsAudioLevel { toolbar.appendAudioLevel(level) }
    case .preview(let text):
      toolbar.preview = text
    case .finishing:
      showFinishing()
      stopMicrophone(session.id, drain: true)
    case .ended(let outcome, let stopCapture):
      dictation = nil
      toolbar.preview = nil
      if stopCapture { stopMicrophone(session.id, drain: false) }
      notice = nil
      switch outcome {
      case .failed(let issue):
        notice = issue
      case .transcript(let transcript):
        let target = session.target
        let insertion =
          DictationText.addsSpaces(for: textDocumentProxy.keyboardType)
          ? DictationText.forInsertion(
            transcript, before: target.before, after: target.after, selection: target.selection)
          : transcript
        textDocumentProxy.insertText(insertion)
        session.didInsertTranscript()
      case .cancelled:
        break
      }
      showIdle()
    }
  }

  // Seconds left before the session stops itself, once that is close enough to show.
  private var remainingRecordingSeconds: Int? {
    guard let recordingEnds else { return nil }
    let remaining = (recordingEnds - DictationClock.continuous.now) / .seconds(1)
    guard remaining <= Double(DictationToolbar.countdownSeconds) else { return nil }
    return max(0, Int(remaining.rounded(.up)))
  }

  // The last live transcript stays visible until the final text is inserted.
  private func showFinishing() {
    toolbar.phase = .finishing
    toolbar.issue = nil
    toolbar.microphoneEnabled = false
    toolbar.audioLevels.removeAll()
    toolbar.remainingSeconds = nil
  }

  // Typing continues past a notice, so the notice goes away. Typing during dictation ends it.
  fileprivate func willType() {
    if let dictation {
      dictation.discard()
    } else if let shown = notice {
      notice = nil
      if toolbar.issue == shown { toolbar.issue = nil }
    }
  }

  private func endDictation() {
    dictation?.cancel()
  }

  private func stopMicrophone(_ id: UUID, drain: Bool) {
    guard let microphone, microphoneCloseDeadline == nil else { return }
    let providesFeedback = visible && hostActive
    let cues = DictationTone.routePlaysCues
    let playTone = providesFeedback && cues && settings.isEnabled(.dictationSounds)
    microphoneCloseDeadline = Task { [weak self, weak microphone] in
      do { try await Task.sleep(for: DictationTimeout.microphoneClose) } catch { return }
      guard let microphone else { return }
      self?.microphoneDidStop(microphone, session: id, closed: false, playHaptic: false)
    }
    Task { [weak self] in
      let closed = await microphone.stop(id, drain: drain, playTone: playTone)
      self?.microphoneDidStop(
        microphone, session: id, closed: closed, playHaptic: providesFeedback && !cues)
    }
  }

  private func microphoneDidStop(
    _ microphone: WebMicrophone, session id: UUID, closed: Bool, playHaptic: Bool
  ) {
    guard self.microphone === microphone else { return }
    microphoneCloseDeadline?.cancel()
    microphoneCloseDeadline = nil
    if closed, playHaptic, visible, hostActive, !DictationTone.routePlaysCues {
      playDictationHaptic()
    }
    OtherAudio.shared.resumeAfterCapture(for: id)
    if !closed {
      microphone.invalidate()
      self.microphone = nil
    }
    if let dictation, dictation.id == id {
      dictation.microphoneDidStop()
    } else {
      showIdle()
    }
  }

  private final class TypingActions: StandardKeyboardActionHandler {
    override func action(
      for gesture: Keyboard.Gesture, on action: KeyboardAction
    ) -> KeyboardAction.GestureAction? {
      guard let perform = super.action(for: gesture, on: action) else { return nil }
      return { controller in
        (controller as? KeyboardViewController)?.willType()
        perform(controller)
      }
    }
  }
}

private struct EvenPhraseKeyboardView: View {
  @ObservedObject var context: KeyboardContext
  @ObservedObject var document: KeyboardControllerContext
  let services: KeyboardServices
  let toolbar: DictationToolbar

  var body: some View {
    if let type = document.textDocumentProxy.keyboardType, type.isNumberPad {
      numberPad(
        decimalSeparator: type == .decimalPad ? Locale.current.decimalSeparator ?? "." : nil)
    } else {
      standardKeyboard
    }
  }

  private var standardKeyboard: some View {
    KeyboardView(
      layout: layout,
      services: services,
      buttonContent: { $0.view },
      buttonView: { $0.view },
      collapsedView: { $0.view },
      emojiKeyboard: { _ in EmptyView() },
      toolbar: { _ in
        DictationToolbarView(toolbar: toolbar)
      }
    )
  }

  private var layout: KeyboardLayout {
    var layout = KeyboardLayout.standard(for: context)
    layout.remove { item in
      switch item.action {
      case .keyboardType(.emojis), .toggleKeyboardType(.emojis), .dictation: true
      default: false
      }
    }
    return layout
  }

  private func numberPad(decimalSeparator: String?) -> some View {
    let actions: KeyboardAction.Row =
      .init(characters: "123456789") + [
        decimalSeparator.map(KeyboardAction.character) ?? .none, .character("0"), .backspace,
      ]
    let keySpacing: CGFloat = 8
    let keyHeight = KeyboardLayoutConfiguration.standard(for: context).rowHeight - keySpacing
    let column = GridItem(.flexible(minimum: 0), spacing: keySpacing)
    return VStack(spacing: 0) {
      LazyVGrid(columns: [column, column, column], spacing: keySpacing) {
        ForEach(actions, id: \.self) { action in
          Group {
            if action == .none {
              Color.clear.accessibilityHidden(true)
            } else {
              Keyboard.Button(
                action: action,
                actionHandler: services.actionHandler,
                repeatTimer: services.repeatGestureTimer,
                calloutContext: nil
              ) { content in
                content.frame(maxWidth: .infinity, maxHeight: .infinity)
              }
            }
          }
          .frame(height: keyHeight)
        }
      }
      .keyboardButtonStyle { parameters in
        var style = parameters.standardStyle()
        style.cornerRadius = 18
        return style
      }
      .padding(.vertical, keySpacing / 2)

      if context.needsInputModeSwitchKey {
        Keyboard.NextKeyboardButton {
          Keyboard.ButtonContent(action: .nextKeyboard)
            .frame(width: 44, height: 44)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
    .padding(.horizontal, 6)
  }
}

extension UIKeyboardType {
  fileprivate var isNumberPad: Bool {
    switch self {
    case .numberPad, .asciiCapableNumberPad, .decimalPad: true
    default: false
    }
  }
}
