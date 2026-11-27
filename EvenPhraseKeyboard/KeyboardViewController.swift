import KeyboardKit
import OSLog
import SwiftUI
import UIKit

@MainActor
final class KeyboardViewController: KeyboardInputViewController {
    private struct InsertionTarget: Equatable {
        let document: UUID
        let before: String?
        let selection: String?
        let after: String?
    }

    private final class Dictation {
        let id = UUID()
        let target: InsertionTarget
        let model: SpeechModel
        let options: DictationOptions
        let simulate: Bool
        let tappedAt: ContinuousClock.Instant
        var apiKey: String?
        var stream: (any LiveSpeechStream)?
        var sampleRate = 0
        var frameCount = 0
        var lastFrameAt: ContinuousClock.Instant?
        var sending = false
        var finishing = false
        var drained = false
        var stoppedAt: ContinuousClock.Instant?

        init(
            target: InsertionTarget, model: SpeechModel, options: DictationOptions, apiKey: String, simulate: Bool,
            tappedAt: ContinuousClock.Instant
        ) {
            self.target = target
            self.model = model
            self.options = options
            self.apiKey = apiKey
            self.simulate = simulate
            self.tappedAt = tappedAt
        }
    }

    private let toolbar = DictationToolbar()
    private let settings = VoiceSettings()
    #if DEBUG
    private let timingLog = Logger(subsystem: "me.tianshilei.evenphrase.keyboard", category: "DictationTiming")
    #endif
    private var visible = false
    private var microphone: WebMicrophone?
    private var dictation: Dictation?
    private var deadline: Task<Void, Never>?
    private var microphoneCloseDeadline: Task<Void, Never>?
    private var notice: DictationIssue?
    private var showsAudioLevel = true

    override func viewWillSetupKeyboardKit() {
        setupKeyboardKit(for: KeyboardApp(name: "EvenPhrase", locales: [Locale(identifier: "en_US")])) { [weak self] _ in
            guard let self else { return }
            self.services.actionHandler = TypingActions(controller: self)
            self.state.keyboardSettings.spacebarLongPressBehavior = .moveInputCursor
        }
    }

    override func viewWillSetupKeyboardView() {
        setupKeyboardView { [toolbar] controller in
            EnglishKeyboardView(
                context: controller.state.keyboardContext,
                services: controller.services,
                toolbar: toolbar
            )
        }
    }

    override var isAutocompleteEnabled: Bool { false }

    override func viewDidLoad() {
        super.viewDidLoad()
        hasDictationKey = true
        toolbar.onMicrophoneTap = { [weak self] in self?.micTapped() }
        toolbar.onCancel = { [weak self] in self?.endDictation() }
        toolbar.onLanguageChange = { [weak self] language, model in
            self?.changeLanguage(language, for: model)
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        applyKeyboardPreferences()
        super.viewWillAppear(animated)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        visible = true
        notice = nil
        showIdle()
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
        if keyboard.isAutocapitalizationEnabled != capitalization { keyboard.isAutocapitalizationEnabled = capitalization }
        if keyboard.isCapsLockShortcutEnabled != capsLock { keyboard.isCapsLockShortcutEnabled = capsLock }
        if keyboard.isPeriodShortcutEnabled != periodShortcut { keyboard.isPeriodShortcutEnabled = periodShortcut }
        if keyboard.isCharacterPreviewEnabled != characterPreview { keyboard.isCharacterPreviewEnabled = characterPreview }

        if !capsLock && state.keyboardContext.keyboardCase == .capsLocked { setKeyboardCase(.lowercased) }
        setPreferredKeyboardCase()

        let feedback = state.feedbackSettings
        let sounds = settings.isEnabled(.keySounds)
        let haptics = settings.isEnabled(.keyHaptics)
        if feedback.isAudioFeedbackEnabled != sounds { feedback.isAudioFeedbackEnabled = sounds }
        if feedback.isHapticFeedbackEnabled != haptics { feedback.isHapticFeedbackEnabled = haptics }
        showsAudioLevel = settings.isEnabled(.audioLevel)
    }

    private func tapHaptic() {
        if state.feedbackSettings.isHapticFeedbackEnabled, state.feedbackContext.isHapticFeedbackAvailable {
            services.feedbackService.triggerHapticFeedback(.lightImpact)
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        visible = false
        endDictation()
        super.viewWillDisappear(animated)
    }

    override func textDidChange(_ textInput: (any UITextInput)?) {
        super.textDidChange(textInput)
        guard visible else { return }
        checkInputTarget()
    }

    override func selectionDidChange(_ textInput: (any UITextInput)?) {
        super.selectionDidChange(textInput)
        guard visible else { return }
        checkInputTarget()
    }

    private var insertionTarget: InsertionTarget? {
        let proxy = textDocumentProxy
        guard let document = EvenPhraseDocumentIdentifier(proxy) as UUID? else { return nil }
        return InsertionTarget(
            document: document,
            before: proxy.documentContextBeforeInput,
            selection: proxy.selectedText,
            after: proxy.documentContextAfterInput
        )
    }

    private func checkInputTarget() {
        if let dictation, !isCurrentTarget(dictation) { endDictation() }
    }

    private func isCurrentTarget(_ dictation: Dictation) -> Bool {
        visible && hasFullAccess && dictation.target == insertionTarget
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
        toolbar.status = issue?.message
        toolbar.recovery = issue?.settingsDestination
        toolbar.audioLevel = nil
        toolbar.languages = .init(model: model, selected: settings.languages(for: model))
        if enabled, setupIssue == nil, microphone == nil { prepareMicrophone() }
    }

    private func readAPIKey(for provider: SpeechProvider) -> Result<String, DictationIssue> {
        do {
            guard let key = try settings.apiKey(for: provider) else { return .failure(.missingKey(provider)) }
            return .success(key)
        } catch {
            return .failure(.keyUnavailable)
        }
    }

    private func changeLanguage(_ language: SpeechLanguage?, for model: SpeechModel) {
        guard settings.speechSelection.model == model else { return }
        do {
            if let language {
                try settings.toggleLanguage(language, for: model)
            } else {
                try settings.setLanguages([], for: model)
            }
            notice = nil
        } catch {
            notice = .message("Couldn’t save languages")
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
            captureView.heightAnchor.constraint(equalToConstant: 4)
        ])
    }

    private func micTapped() {
        if let dictation {
            if toolbar.phase == .starting {
                endDictation()
            } else {
                tapHaptic()
                stopDictation(dictation)
            }
            return
        }
        guard visible, hasFullAccess, microphoneCloseDeadline == nil else { return }
        let tappedAt = ContinuousClock.now
        let model = settings.speechSelection.model
        guard let target = insertionTarget,
              case .success(let apiKey) = readAPIKey(for: model.provider) else {
            showIdle()
            return
        }
        if microphone == nil { prepareMicrophone() }

        let started = Dictation(
            target: target, model: model, options: settings.dictationOptions(for: model),
            apiKey: apiKey, simulate: settings.usesSimulatedSpeech, tappedAt: tappedAt
        )
        dictation = started
        notice = nil
        toolbar.phase = .starting
        toolbar.status = "Starting microphone…"
        microphone?.start(started.id, preferredSampleRate: model.preferredSampleRate)

        let id = started.id
        deadline = Task { [weak self] in
            do {
                while !Task.isCancelled {
                    try await Task.sleep(for: .seconds(1))
                    guard let self, let active = self.dictation, active.id == id else { return }
                    let now = ContinuousClock.now
                    let duration = active.tappedAt.duration(to: now)
                    if let lastFrameAt = active.lastFrameAt {
                        if lastFrameAt.duration(to: now) >= .seconds(2) {
                            self.endDictation(.microphoneInterrupted)
                            return
                        }
                    } else if duration >= .seconds(6) {
                        self.endDictation(.message("Microphone did not start. Tap to retry."))
                        return
                    }
                    if duration >= .seconds(120) {
                        self.stopDictation(active)
                        return
                    }
                }
            } catch {}
        }
    }

    private func capture(_ event: WebMicrophone.Event) {
        guard let active = dictation else { return }
        guard visible, hasFullAccess else {
            endDictation()
            return
        }
        switch event {
        case .format(let sampleRate):
            guard let apiKey = active.apiKey else { return }
            active.sampleRate = sampleRate
            let id = active.id
            active.apiKey = nil
            do {
                let stream = try SpeechStreamFactory.make(
                    model: active.model, apiKey: apiKey, options: active.options, settings: settings,
                    sampleRate: sampleRate, simulate: active.simulate
                ) { [weak self] event in self?.receiveSpeechEvent(event, id: id) }
                active.stream = stream
                stream.connect()
            } catch {
                endDictation(.message(error.localizedDescription))
            }
        case .samples(let audio, let peak):
            guard let stream = active.stream else { return }
            active.frameCount += audio.count / MemoryLayout<Int16>.size
            active.lastFrameAt = .now
            if !active.finishing {
                if toolbar.phase == .starting {
                    toolbar.phase = .listening
                    tapHaptic()
                    #if DEBUG
                    let elapsed = active.tappedAt.duration(to: .now)
                    timingLog.debug("Tap to first PCM: \(elapsed.description, privacy: .public)")
                    #endif
                }
                showRecording(active)
                if showsAudioLevel {
                    toolbar.audioLevel = min(1, Float(peak) / 16_384)
                }
            }
            stream.append(audio)
        case .drained:
            guard active.finishing else { return }
            active.drained = true
            if active.frameCount > 0 {
                active.stream?.finish()
            } else {
                endDictation(.message("No speech recognized"))
            }
        case .failed(let issue):
            endDictation(issue)
        }
    }

    private func showRecording(_ active: Dictation) {
        let duration = active.frameCount / active.sampleRate
        let elapsed = "\(duration / 60):\(String(format: "%02d", duration % 60))"
        let status = active.sending ? "Listening · \(elapsed)" : "Listening · Connecting"
        if toolbar.status != status { toolbar.status = status }
    }

    private func receiveSpeechEvent(_ event: SpeechStreamEvent, id: UUID) {
        guard let active = dictation, active.id == id else { return }
        switch event {
        case .sendingAudio:
            active.sending = true
            if !active.finishing { showRecording(active) }
        case .preview(let text):
            if !active.finishing, active.options.livePreview, isCurrentTarget(active) {
                toolbar.preview = text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        case .transcript(let text):
            guard isCurrentTarget(active) else {
                endDictation()
                return
            }
            guard !text.isEmpty else {
                endDictation(.message("No speech recognized"))
                return
            }
            let insertion = (textDocumentProxy.keyboardType ?? .default) == .default
                ? DictationInsertion.text(
                    text, before: active.target.before, after: active.target.after, selection: active.target.selection
                )
                : text
            endDictation()
            textDocumentProxy.insertText(insertion)
            #if DEBUG
            if let stoppedAt = active.stoppedAt {
                let elapsed = stoppedAt.duration(to: .now)
                timingLog.debug("Stop to insertion: \(elapsed.description, privacy: .public)")
            }
            #endif
        case .failed(let issue):
            endDictation(issue)
        }
    }

    private func stopDictation(_ active: Dictation) {
        guard !active.finishing else { return }
        active.finishing = true
        active.stoppedAt = .now
        toolbar.phase = .finishing
        toolbar.preview = nil
        toolbar.microphoneEnabled = false
        toolbar.audioLevel = nil
        toolbar.status = "Transcribing…"
        deadline?.cancel()
        let id = active.id
        deadline = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(8))
                if self?.dictation?.id == id {
                    self?.endDictation(.message("Transcription timed out. Tap to retry."))
                }
            } catch {}
        }
        stopMicrophone(id, drain: true)
    }

    private func endDictation(_ issue: DictationIssue? = nil) {
        guard let active = dictation else { return }
        dictation = nil
        toolbar.preview = nil
        notice = issue
        deadline?.cancel()
        deadline = nil
        active.stream?.cancel()
        if !active.finishing { stopMicrophone(active.id, drain: false) }
        showIdle()
    }

    private func stopMicrophone(_ id: UUID, drain: Bool) {
        guard let microphone, microphoneCloseDeadline == nil else { return }
        microphoneCloseDeadline = Task { [weak self, weak microphone] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            guard let microphone else { return }
            self?.microphoneDidStop(microphone, session: id, closed: false)
        }
        Task { [weak self] in
            let closed = await microphone.stop(id, drain: drain)
            self?.microphoneDidStop(microphone, session: id, closed: closed)
        }
    }

    private func microphoneDidStop(_ microphone: WebMicrophone, session id: UUID, closed: Bool) {
        guard self.microphone === microphone else { return }
        microphoneCloseDeadline?.cancel()
        microphoneCloseDeadline = nil
        if !closed {
            microphone.invalidate()
            self.microphone = nil
        }
        if let active = dictation, active.id == id, !active.drained {
            endDictation(.message("Microphone did not stop. Tap to retry."))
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
                (controller as? KeyboardViewController)?.endDictation()
                perform(controller)
            }
        }
    }
}

private struct EnglishKeyboardView: View {
    @ObservedObject var context: KeyboardContext
    let services: KeyboardServices
    let toolbar: DictationToolbar

    var body: some View {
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
}
