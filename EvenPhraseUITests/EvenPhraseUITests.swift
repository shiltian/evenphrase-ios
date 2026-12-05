import UIKit
import XCTest

@MainActor
final class EvenPhraseUITests: XCTestCase {
  private let companion = XCUIApplication(bundleIdentifier: "me.tianshilei.evenphrase")
  private let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
  private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
  private let host = XCUIApplication(bundleIdentifier: "me.tianshilei.evenphrase.testhost")

  override func setUp() async throws {
    try await super.setUp()
    continueAfterFailure = false
    await MainActor.run {
      companion.launchArguments = ["--simulate-speech"]
    }
  }

  override func tearDown() async throws {
    await MainActor.run {
      companion.launchArguments = []
      companion.launch()
    }
    try await super.tearDown()
  }

  func testTypingSwitchesApplyWithoutFullAccess() {
    enableKeyboard(fullAccess: false)
    for enabled in [false, true] {
      companion.launch()
      let preferences = companion.buttons["keyboard-preferences"]
      for _ in 0..<5 where !preferences.isHittable { companion.swipeUp() }
      XCTAssertTrue(preferences.isHittable, companion.debugDescription)
      preferences.tap()
      XCTAssertTrue(companion.navigationBars["Keyboard"].waitForExistence(timeout: 5))
      setSwitch("keyboard-auto-capitalization", enabled: enabled)
      setSwitch("keyboard-caps-lock", enabled: enabled)
      setSwitch("keyboard-period-shortcut", enabled: enabled)
      if UIDevice.current.userInterfaceIdiom == .phone {
        setSwitch("keyboard-character-preview", enabled: enabled)
      }
      companion.terminate()

      let input = openHostField()
      XCTAssertFalse(host.buttons["keyboard-microphone"].isEnabled)
      typingKey("a").tap()
      XCTAssertEqual(input.value as? String, enabled ? "A" : "a")
      if !enabled {
        typingKey("Shift").tap()
        typingKey("b").tap()
        XCTAssertEqual(input.value as? String, "aB")
      }

      typingKey("Shift").doubleTap()
      typingKey("b").tap()
      typingKey("c").tap()
      let word = input.value as? String ?? ""
      XCTAssertTrue(word.hasSuffix(enabled ? "BC" : "c"), word)

      typingKey("Space").doubleTap()
      XCTAssertEqual(input.value as? String, word + (enabled ? ". " : "  "))
    }
  }

  func testNumberPadsFollowTheFocusedFieldWithoutFullAccess() {
    enableKeyboard(fullAccess: false)
    let text = openHostField()
    let letter = host.keys.matching(NSPredicate(format: "label ==[c] %@", "a")).firstMatch
    let mic = host.buttons["keyboard-microphone"]
    XCTAssertTrue(letter.exists, host.debugDescription)

    let wholeNumber = host.textFields["host-whole-number"]
    wholeNumber.tap()
    let one = typingKey("1")
    let backspace = typingKey("Backspace")
    XCTAssertFalse(mic.exists, host.debugDescription)
    XCTAssertFalse(host.buttons["keyboard-menu"].exists)
    XCTAssertFalse(letter.exists, host.debugDescription)
    XCTAssertLessThan(one.frame.midY, typingKey("4").frame.midY)
    XCTAssertLessThan(typingKey("4").frame.midY, typingKey("7").frame.midY)
    XCTAssertFalse(host.keys["."].exists)
    XCTAssertFalse(host.keys[","].exists)
    one.tap()
    typingKey("2").tap()
    backspace.tap()
    XCTAssertEqual(wholeNumber.value as? String, "1")
    attachScreen("Whole number keypad")
    XCTAssertEqual(typingKey("0").frame.midX, typingKey("8").frame.midX, accuracy: 1)
    XCTAssertEqual(backspace.frame.midX, typingKey("9").frame.midX, accuracy: 1)

    let decimal = host.textFields["host-decimal-number"]
    decimal.tap()
    let separator = Locale.current.decimalSeparator ?? "."
    let decimalKey = typingKey(separator)
    XCTAssertEqual(decimalKey.frame.midX, typingKey("7").frame.midX, accuracy: 1)
    typingKey("2").tap()
    decimalKey.tap()
    typingKey("5").tap()
    XCTAssertEqual(decimal.value as? String, "2\(separator)5")
    XCTAssertFalse(letter.exists)
    XCTAssertFalse(mic.exists)
    attachScreen("Decimal keypad")

    let asciiNumber = host.textFields["host-ascii-number"]
    asciiNumber.tap()
    typingKey("0").tap()
    XCTAssertEqual(asciiNumber.value as? String, "0")
    XCTAssertFalse(host.keys[separator].exists, host.debugDescription)
    XCTAssertFalse(letter.exists)
    XCTAssertFalse(mic.exists)

    text.tap()
    typeTestLetter(into: text)
    XCTAssertTrue(mic.exists, host.debugDescription)
  }

  func testStoredAPIKeyUsesOneEditableField() {
    companion.launch()
    let credentials = companion.buttons["speech-credentials"]
    credentials.tap()

    let masked = companion.secureTextFields["provider-api-key"]
    let revealed = companion.textFields["provider-api-key"]
    let visibility = companion.buttons["api-key-visibility"]
    let save = companion.buttons["save-api-key"]
    let remove = companion.buttons["Remove API Key"]
    XCTAssertTrue(masked.waitForExistence(timeout: 5))
    if remove.exists { remove.tap() }

    masked.tap()
    masked.typeText("simulator-")
    visibility.tap()
    XCTAssertTrue(revealed.waitForExistence(timeout: 5))
    XCTAssertEqual(revealed.value as? String, "simulator-")
    revealed.typeText("fixture-key")
    XCTAssertEqual(revealed.value as? String, "simulator-fixture-key")
    confirmKeySave()

    XCTAssertTrue(masked.waitForExistence(timeout: 5))
    XCTAssertFalse(save.isEnabled)
    companion.navigationBars.buttons.firstMatch.tap()
    XCTAssertTrue(credentials.label.contains("Saved"), credentials.debugDescription)
    attachScreen("Settings with saved API key")

    companion.terminate()
    companion.launch()
    credentials.tap()
    XCTAssertTrue(masked.waitForExistence(timeout: 5))
    XCTAssertFalse(save.isEnabled)

    visibility.tap()
    XCTAssertTrue(revealed.waitForExistence(timeout: 5))
    XCTAssertEqual(revealed.value as? String, "simulator-fixture-key")
    revealed.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
    revealed.typeText("-edited")
    visibility.tap()
    XCTAssertTrue(masked.waitForExistence(timeout: 5))
    confirmKeySave()

    visibility.tap()
    XCTAssertTrue(revealed.waitForExistence(timeout: 5))
    XCTAssertEqual(revealed.value as? String, "simulator-fixture-key-edited")
    XCUIDevice.shared.press(.home)
    companion.activate()
    XCTAssertTrue(masked.waitForExistence(timeout: 5))
    XCTAssertFalse(save.isEnabled)
    remove.tap()
    XCTAssertFalse(remove.exists)
    companion.navigationBars.buttons.firstMatch.tap()
    XCTAssertTrue(credentials.label.contains("Required"), credentials.debugDescription)
  }

  func testKeyboardRunsInAnotherAppWithCompanionTerminated() {
    allowMicrophone()
    companion.navigationBars.buttons.firstMatch.tap()
    chooseSpeechModel("Nova-3 Multilingual")
    chooseSpeechLanguages(["en", "zh"])
    companion.buttons["speech-credentials"].tap()
    let removeKey = companion.buttons["Remove API Key"]
    if removeKey.exists { removeKey.tap() }
    companion.terminate()
    enableKeyboard(fullAccess: false)

    let mic = host.buttons["keyboard-microphone"]
    let status = dictationStatus
    var input = openHostField()
    XCTAssertFalse(mic.isEnabled)
    XCTAssertEqual(status.label, "Allow Full Access in Settings")
    typeTestLetter(into: input)
    let typedOffline = input.value as? String ?? ""
    typingKey("Keyboard Type - numeric").tap()
    typingKey("1").tap()
    XCTAssertEqual(input.value as? String, typedOffline + "1")
    typingKey("Backspace").tap()
    XCTAssertEqual(input.value as? String, typedOffline)
    let letters = host.keys.matching(
      NSPredicate(format: "label BEGINSWITH[c] %@", "Keyboard Type - alphabetic")
    ).firstMatch
    XCTAssertTrue(letters.waitForExistence(timeout: 4), host.debugDescription)
    letters.tap()
    attachScreen("KeyboardKit typing without Full Access")

    host.buttons["keyboard-menu"].tap()
    XCTAssertTrue(host.buttons["Open EvenPhrase"].firstMatch.waitForExistence(timeout: 5))
    XCTAssertFalse(host.buttons["Auto-detect"].exists)
    XCTAssertFalse(host.buttons["Add Languages"].exists)

    enableKeyboard()
    input = openHostField()
    XCTAssertFalse(mic.isEnabled)
    XCTAssertEqual(status.label, "Add the provider’s API key in EvenPhrase")
    typeTestLetter(into: input)

    host.buttons["keyboard-menu"].tap()
    tapToolbarLink("Open Deepgram API Key")
    XCTAssertTrue(companion.navigationBars["Deepgram API Key"].waitForExistence(timeout: 5))

    saveSimulatedKey()
    companion.terminate()
    XCTAssertEqual(companion.state, .notRunning)

    input = openHostField()
    let transitions = host.staticTexts["host-inactive-transitions"].label
    typeTestLetter(into: input)
    let typed = input.value as? String ?? ""
    XCTAssertTrue(mic.isEnabled)

    XCTAssertFalse(status.exists)

    for attempt in 1...2 {
      XCTAssertEqual(host.state, .runningForeground)
      mic.tap()
      waitUntilStreaming()
      attachScreen("Capture attempt \(attempt)")
      XCTAssertEqual(companion.state, .notRunning)
      XCTAssertEqual(host.state, .runningForeground)
      XCTAssertEqual(host.staticTexts["host-inactive-transitions"].label, transitions)

      mic.tap()
      let expected = typed + String(repeating: " Hello from the keyboard.", count: attempt)
      waitFor(NSPredicate(format: "value == %@", expected), on: input, timeout: 7)
      attachScreen("After Stop \(attempt)")
      XCTAssertEqual(host.state, .runningForeground)
      XCTAssertEqual(host.staticTexts["host-inactive-transitions"].label, transitions)
      XCTAssertEqual(companion.state, .notRunning)
    }

    mic.tap()
    waitUntilStreaming()
    let letter = typingKey("b")
    let typedDuringRecording = (input.value as? String ?? "") + letter.label
    letter.tap()
    waitFor(NSPredicate(format: "enabled == true"), on: mic, timeout: 4)
    XCTAssertEqual(input.value as? String, typedDuringRecording)
    XCTAssertEqual(status.label, "Dictation discarded")

    let previousText = input.value as? String
    mic.tap()
    waitUntilStreaming()
    host.buttons["keyboard-cancel"].tap()
    waitFor(NSPredicate(format: "enabled == true"), on: mic, timeout: 4)
    XCTAssertEqual(input.value as? String, previousText)
    XCTAssertFalse(status.exists)

    mic.tap()
    waitUntilStreaming()
    let second = host.textFields["host-second-input"]
    second.tap()
    waitFor(NSPredicate(format: "label == %@", "Dictate"), on: mic, timeout: 4)
    XCTAssertEqual(input.value as? String, previousText)
    XCTAssertEqual(second.value as? String, "Second field")
    XCTAssertEqual(status.label, "Dictation discarded")
    XCTAssertEqual(host.staticTexts["host-inactive-transitions"].label, transitions)
    XCTAssertEqual(companion.state, .notRunning)

    host.buttons["keyboard-menu"].tap()
    let autoDetect = host.buttons["Auto-detect"].firstMatch
    XCTAssertTrue(autoDetect.waitForExistence(timeout: 4), host.debugDescription)
    XCTAssertTrue(host.buttons["🇺🇸 English"].exists, host.debugDescription)
    XCTAssertTrue(host.buttons["🇨🇳 Mandarin Chinese"].exists, host.debugDescription)
    autoDetect.tap()
    XCTAssertFalse(status.exists)

    companion.launch()
    companion.buttons["speech-credentials"].tap()
    XCTAssertTrue(companion.navigationBars["Deepgram API Key"].waitForExistence(timeout: 5))
    companion.terminate()
    _ = openHostField()
    XCTAssertTrue(mic.isEnabled)
    XCTAssertFalse(status.exists)
  }

  func testToolbarMenuOpensEvenPhrase() {
    companion.launch()
    chooseSpeechModel("Nova-3 Multilingual")
    chooseSpeechLanguages(["yue"])
    chooseSpeechModel("STT v6 Real-Time")
    companion.terminate()
    enableKeyboard()
    _ = openHostField()
    attachScreen("Dictation toolbar")

    host.buttons["keyboard-menu"].tap()
    XCTAssertTrue(host.buttons["Clear Saved Languages"].firstMatch.waitForExistence(timeout: 5))
    XCTAssertFalse(host.buttons["Auto-detect"].exists)
    tapToolbarLink("Open EvenPhrase")

    // The system opens the link without the simulator test launch arguments.
    companion.launch()
    chooseSpeechModel("Nova-3 Multilingual")
    let languages = companion.buttons["speech-languages"]
    XCTAssertTrue(languages.label.contains("Cantonese"), languages.debugDescription)
  }

  func testSettingsFollowPreferredLanguage() {
    let translations = [
      ("es", "Idiomas de dictado", "inglés", "Clave API"),
      ("zh-Hans", "听写语言", "英语", "API 密钥"),
      ("fr", "Speech Languages", "English", "API key"),
    ]
    for (language, languagesTitle, english, keyPlaceholder) in translations {
      companion.launchArguments = ["--simulate-speech", "-AppleLanguages", "(\(language))"]
      companion.launch()
      chooseSpeechModel("Nova-3 Multilingual")
      XCTAssertTrue(companion.buttons["speech-model"].label.contains("Deepgram"))

      companion.buttons["speech-credentials"].tap()
      let key = companion.secureTextFields["provider-api-key"]
      XCTAssertTrue(key.waitForExistence(timeout: 5))
      XCTAssertEqual(key.placeholderValue, keyPlaceholder)
      companion.navigationBars.buttons.firstMatch.tap()

      let languages = companion.buttons["speech-languages"]
      XCTAssertTrue(languages.label.contains(languagesTitle), languages.debugDescription)
      languages.tap()
      let englishRow = companion.buttons["language-en"]
      for _ in 0..<10 where !englishRow.isHittable { companion.swipeUp() }
      XCTAssertEqual(englishRow.label, english)
    }
  }

  func testModelSettingsFollowSelectedModel() {
    companion.launch()
    chooseSpeechModel("Nova-3 Multilingual")
    attachScreen("Speech model and dictation settings")
    XCTAssertTrue(companion.buttons["Vocabulary Hints"].exists)
    chooseSpeechLanguages(["yue"])
    openModelSettings("Nova-3 Multilingual")

    let smartFormatting = companion.switches["model-smart-formatting"]
    let automaticPunctuation = companion.switches["model-automatic-punctuation"]
    let spokenPunctuation = companion.switches["model-spoken-punctuation"]
    setSwitch("model-smart-formatting", enabled: false)
    setSwitch("model-automatic-punctuation", enabled: false)
    XCTAssertFalse(spokenPunctuation.isEnabled)
    setSwitch("model-smart-formatting", enabled: true)
    XCTAssertFalse(automaticPunctuation.isEnabled)
    XCTAssertEqual(automaticPunctuation.value as? String, "1")
    XCTAssertTrue(spokenPunctuation.isEnabled)
    companion.navigationBars["Nova-3 Multilingual"].buttons.firstMatch.tap()

    chooseSpeechModel("STT v6 Real-Time")
    openModelSettings("STT v6 Real-Time")
    XCTAssertFalse(smartFormatting.exists)
    let strictHints = companion.switches["model-strict-language-hints"]
    XCTAssertFalse(strictHints.isEnabled)
    companion.navigationBars["STT v6 Real-Time"].buttons.firstMatch.tap()
    chooseSpeechLanguages(["en"])
    openModelSettings("STT v6 Real-Time")
    XCTAssertTrue(strictHints.isEnabled)
    setSwitch("model-strict-language-hints", enabled: true)
    companion.navigationBars["STT v6 Real-Time"].buttons.firstMatch.tap()

    chooseSpeechModel("GPT-Live-Transcribe")
    openModelSettings("GPT-Live-Transcribe")
    XCTAssertFalse(strictHints.exists)
    XCTAssertTrue(companion.buttons["model-transcription-delay"].exists)
    let noiseReduction = companion.buttons["model-noise-reduction"]
    XCTAssertTrue(noiseReduction.exists)
    noiseReduction.tap()
    companion.buttons["Near Field"].firstMatch.tap()
    let strength = companion.sliders["model-noise-reduction-strength"]
    XCTAssertTrue(strength.waitForExistence(timeout: 5))
    strength.adjust(toNormalizedSliderPosition: 0.6)
    companion.navigationBars["GPT-Live-Transcribe"].buttons.firstMatch.tap()

    chooseSpeechModel("Nova-3 Multilingual")
    openModelSettings("Nova-3 Multilingual")
    XCTAssertEqual(smartFormatting.value as? String, "1")
    setSwitch("model-smart-formatting", enabled: false)
    XCTAssertEqual(automaticPunctuation.value as? String, "0")
    setSwitch("model-automatic-punctuation", enabled: true)
  }

  func testSpeechHintsSaveWhenLeavingThePage() {
    companion.launch()
    chooseSpeechModel("STT v6 Real-Time")
    let error = companion.staticTexts["settings-error"]

    let vocabulary = companion.buttons["Vocabulary Hints"]
    let terms = companion.descendants(matching: .any).matching(identifier: "vocabulary-terms")
      .firstMatch
    let vocabularyBack = companion.navigationBars["Vocabulary Hints"].buttons.firstMatch
    vocabulary.tap()
    replaceText(in: terms, with: "EvenPhrase")
    vocabularyBack.tap()
    vocabulary.tap()
    XCTAssertTrue(terms.waitForExistence(timeout: 5))
    XCTAssertEqual(terms.value as? String, "EvenPhrase")
    XCTAssertFalse(error.exists)

    terms.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.95)).tap()
    terms.typeText("<")
    XCTAssertTrue(error.waitForExistence(timeout: 5), companion.debugDescription)
    let description = companion.staticTexts.matching(
      NSPredicate(format: "label BEGINSWITH %@", "Add words you often dictate")
    ).firstMatch
    XCTAssertTrue(description.exists, companion.debugDescription)
    attachScreen("Invalid vocabulary hint")
    vocabularyBack.tap()
    vocabulary.tap()
    XCTAssertTrue(terms.waitForExistence(timeout: 5))
    XCTAssertEqual(terms.value as? String, "EvenPhrase")
    XCTAssertFalse(error.exists)
    replaceText(in: terms, with: "")
    vocabularyBack.tap()

    openModelSettings("STT v6 Real-Time")
    let contextEntry = companion.buttons["Recognition Context"]
    let context = companion.descendants(matching: .any).matching(identifier: "recognition-context")
      .firstMatch
    let contextBack = companion.navigationBars["Recognition Context"].buttons.firstMatch
    contextEntry.tap()
    replaceText(in: context, with: "Weekly planning")
    contextBack.tap()
    contextEntry.tap()
    XCTAssertTrue(context.waitForExistence(timeout: 5))
    XCTAssertEqual(context.value as? String, "Weekly planning")
    replaceText(in: context, with: "")
    contextBack.tap()
  }

  func testElevenLabsPricingNoteIsVisible() {
    companion.launch()
    chooseSpeechModel("Scribe v3 Live")
    let note = companion.staticTexts["ElevenLabs charges extra when vocabulary hints are used."]
    companion.buttons["speech-credentials"].tap()
    XCTAssertTrue(note.waitForExistence(timeout: 5), companion.debugDescription)
    attachScreen("ElevenLabs API key")
    companion.navigationBars.buttons.firstMatch.tap()
    companion.buttons["Vocabulary Hints"].tap()
    XCTAssertTrue(note.waitForExistence(timeout: 5), companion.debugDescription)
  }

  func testSonioxAndOpenAIStreamInPlace() {
    allowMicrophone()
    enableKeyboard()

    for (provider, model) in [("Soniox", "STT v6 Real-Time"), ("OpenAI", "GPT-Live-Transcribe")] {
      companion.launch()
      chooseSpeechModel(model)
      verifyStreamingInPlace(provider: provider)
    }
  }

  func testElevenLabsStreamsInPlace() {
    allowMicrophone()
    enableKeyboard()

    companion.launch()
    chooseSpeechModel("Scribe v3 Live")
    chooseSpeechLanguages([])
    setSwitch("keyboard-audio-level", enabled: true)
    verifyStreamingInPlace(provider: "ElevenLabs")

    let input = host.textFields["host-input"]
    let previousText = input.value as? String
    let mic = host.buttons["keyboard-microphone"]
    waitFor(NSPredicate(format: "enabled == true"), on: mic, timeout: 4)
    mic.tap()
    waitUntilStreaming()

    let wholeNumber = host.textFields["host-whole-number"]
    wholeNumber.tap()
    _ = typingKey("1")
    XCTAssertFalse(mic.exists, host.debugDescription)
    XCTAssertEqual(wholeNumber.value as? String, "Whole number")

    input.tap()
    waitFor(NSPredicate(format: "label == %@ AND enabled == true", "Dictate"), on: mic, timeout: 5)
    XCTAssertEqual(input.value as? String, previousText)
  }

  func testLeavingTheHostStopsAndInsertsDictation() {
    allowMicrophone()
    enableKeyboard()
    companion.launch()
    chooseSpeechModel("Nova-3 Multilingual")
    saveSimulatedKey()
    companion.terminate()

    let input = openHostField()
    typingKey("a").tap()
    let typed = input.value as? String ?? ""
    let mic = host.buttons["keyboard-microphone"]
    XCTAssertTrue(mic.isEnabled)
    mic.tap()
    waitUntilStreaming()
    // The simulated provider answers after the keyboard hides, and iOS shows a new keyboard
    // controller on return.
    XCUIDevice.shared.press(.home)
    host.activate()
    waitFor(
      NSPredicate(format: "value == %@", typed + " Hello from the keyboard."), on: input,
      timeout: 7)
    attachScreen("After returning to the host")
  }

  private func verifyStreamingInPlace(provider: String) {
    setSwitch("speech-live-preview", enabled: true)
    saveSimulatedKey()
    companion.navigationBars.buttons.firstMatch.tap()
    let credentials = companion.buttons["speech-credentials"]
    XCTAssertTrue(credentials.waitForExistence(timeout: 5))
    XCTAssertTrue(credentials.label.contains("Saved"), credentials.debugDescription)
    attachScreen("\(provider) settings")
    companion.terminate()

    let input = openHostField()
    let before = input.value as? String
    let transitions = host.staticTexts["host-inactive-transitions"].label
    let mic = host.buttons["keyboard-microphone"]
    XCTAssertTrue(mic.isEnabled)
    let idleMicPosition = mic.frame.midY
    mic.tap()
    waitUntilStreaming()
    let preview = host.descendants(matching: .any).matching(identifier: "dictation-preview")
      .firstMatch
    XCTAssertTrue(preview.waitForExistence(timeout: 5), provider)
    XCTAssertTrue(preview.label.hasPrefix("Hello from"), provider)
    XCTAssertFalse(dictationStatus.exists)
    XCTAssertEqual(mic.frame.midY, idleMicPosition, accuracy: 1)
    XCTAssertEqual(input.value as? String, before)
    attachScreen("\(provider) live preview")

    mic.tap()
    waitFor(NSPredicate(format: "value == %@", "Hello from the keyboard."), on: input, timeout: 7)
    waitFor(NSPredicate(format: "exists == false"), on: preview, timeout: 2)
    XCTAssertEqual(host.state, .runningForeground)
    XCTAssertEqual(host.staticTexts["host-inactive-transitions"].label, transitions)
    XCTAssertEqual(companion.state, .notRunning)
  }

  private func allowMicrophone() {
    companion.launch()
    XCTAssertTrue(companion.navigationBars["EvenPhrase"].waitForExistence(timeout: 5))
    let setup = companion.buttons["keyboard-setup"]
    XCTAssertTrue(setup.isHittable, companion.debugDescription)
    let setupTitle = setup.label
    setup.tap()
    XCTAssertTrue(companion.buttons["setup-api-key"].exists, companion.debugDescription)
    let permission = companion.staticTexts["microphone-permission"]
    XCTAssertTrue(permission.waitForExistence(timeout: 5))
    if permission.label == "Microphone allowed" {
      XCTAssertTrue(setupTitle.contains("Keyboard Setup"))
      return
    }
    XCTAssertTrue(setupTitle.contains("Allow Microphone"))

    companion.buttons["allow-microphone"].tap()
    let alert = springboard.alerts.firstMatch
    if alert.waitForExistence(timeout: 3) {
      let allow = alert.buttons["Allow"].firstMatch
      if allow.exists {
        allow.tap()
      } else {
        alert.buttons["OK"].firstMatch.tap()
      }
    }
    let granted = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "label == %@", "Microphone allowed"), object: permission
    )
    XCTAssertEqual(XCTWaiter.wait(for: [granted], timeout: 5), .completed)
  }

  private func saveSimulatedKey() {
    companion.launch()
    companion.buttons["speech-credentials"].tap()
    let field = companion.secureTextFields["provider-api-key"]
    XCTAssertTrue(field.waitForExistence(timeout: 5))
    let remove = companion.buttons["Remove API Key"]
    if remove.exists { remove.tap() }
    field.tap()
    field.typeText("simulator-fixture-key")
    confirmKeySave()
    XCTAssertTrue(remove.waitForExistence(timeout: 5), companion.debugDescription)
  }

  private func confirmKeySave() {
    companion.buttons["save-api-key"].tap()
    let consent = companion.alerts.buttons["Allow and Save"]
    XCTAssertTrue(consent.waitForExistence(timeout: 4))
    consent.tap()
  }

  private func chooseSpeechModel(_ title: String) {
    let picker = companion.buttons["speech-model"]
    for _ in 0..<5 where !picker.isHittable { companion.swipeDown() }
    XCTAssertTrue(picker.isHittable, companion.debugDescription)
    picker.tap()
    let option = companion.buttons[title].firstMatch
    XCTAssertTrue(option.waitForExistence(timeout: 4), companion.debugDescription)
    XCTAssertFalse(companion.buttons["Select Model"].exists)
    let titles = [
      "Nova-3 Multilingual", "Scribe v3 Live", "GPT-Live-Transcribe", "STT v6 Real-Time",
    ]
    let positions = titles.map { companion.buttons[$0].firstMatch.frame.minY }
    XCTAssertEqual(positions, positions.sorted())
    option.tap()
    XCTAssertTrue(picker.waitForExistence(timeout: 5), companion.debugDescription)
    XCTAssertTrue(picker.label.contains(title), picker.debugDescription)
  }

  private func openModelSettings(_ title: String) {
    let entry = companion.buttons["model-settings"]
    XCTAssertTrue(entry.waitForExistence(timeout: 5))
    entry.tap()
    XCTAssertTrue(companion.navigationBars[title].waitForExistence(timeout: 5))
  }

  private func chooseSpeechLanguages(_ ids: [String]) {
    companion.buttons["speech-languages"].tap()
    let autoDetect = companion.buttons["language-auto"]
    XCTAssertTrue(autoDetect.waitForExistence(timeout: 5))
    autoDetect.tap()
    for id in ids {
      let language = companion.buttons["language-\(id)"]
      for _ in 0..<10 where !language.isHittable { companion.swipeUp() }
      XCTAssertTrue(language.isHittable, companion.debugDescription)
      language.tap()
    }
    companion.navigationBars["Speech Languages"].buttons.firstMatch.tap()
  }

  private func openHostField() -> XCUIElement {
    host.launch()
    let input = host.textFields["host-input"]
    XCTAssertTrue(input.waitForExistence(timeout: 5))
    input.tap()
    selectKeyboard()
    return input
  }

  private func tapToolbarLink(_ title: String) {
    let open = host.descendants(matching: .any).matching(NSPredicate(format: "label == %@", title))
      .firstMatch
    XCTAssertTrue(open.waitForExistence(timeout: 5), host.debugDescription)
    attachScreen("Dictation menu")
    open.tap()
    waitFor(
      NSPredicate(format: "state == %d", XCUIApplication.State.runningForeground.rawValue),
      on: companion, timeout: 8)
  }

  private func typingKey(_ label: String) -> XCUIElement {
    let key = host.keys.matching(NSPredicate(format: "label ==[c] %@", label)).firstMatch
    XCTAssertTrue(key.waitForExistence(timeout: 4), host.debugDescription)
    return key
  }

  private func setSwitch(_ identifier: String, enabled: Bool) {
    let control = companion.switches[identifier]
    // XCTest can report a clipped row as hittable. Keep it clear of the home gesture area.
    let visibleBottom = companion.windows.firstMatch.frame.maxY - 44
    for _ in 0..<5 {
      if control.isHittable, control.frame.maxY <= visibleBottom { break }
      companion.swipeUp()
    }
    XCTAssertTrue(
      control.isHittable && control.frame.maxY <= visibleBottom, companion.debugDescription)
    let value = enabled ? "1" : "0"
    if control.value as? String != value {
      control.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
    }
    XCTAssertEqual(control.value as? String, value)
  }

  private func replaceText(in field: XCUIElement, with text: String) {
    XCTAssertTrue(field.waitForExistence(timeout: 5), companion.debugDescription)
    field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.95)).tap()
    let existing = field.value as? String ?? ""
    field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: existing.count) + text)
  }

  private func typeTestLetter(into field: XCUIElement) {
    let letter = typingKey("a")
    let label = letter.label
    letter.tap()
    XCTAssertEqual(field.value as? String, label)
  }

  // The visible toolbar shows notices only. Dictation progress is in the mic's VoiceOver text.
  private var dictationStatus: XCUIElement {
    host.descendants(matching: .any).matching(identifier: "dictation-status").firstMatch
  }

  // The mic reports elapsed time once audio reaches the provider.
  private func waitUntilStreaming() {
    waitFor(
      NSPredicate(format: "label == %@ AND value BEGINSWITH %@", "Stop dictation", "0:"),
      on: host.buttons["keyboard-microphone"], timeout: 8)
  }

  private func waitFor(_ predicate: NSPredicate, on element: XCUIElement, timeout: TimeInterval) {
    let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
    XCTAssertEqual(
      XCTWaiter.wait(for: [expectation], timeout: timeout), .completed, host.debugDescription)
  }

  private func enableKeyboard(fullAccess allowsFullAccess: Bool = true) {
    settings.launch()
    for _ in 0..<4 {
      let back = settings.navigationBars.buttons.firstMatch
      if settings.navigationBars["Settings"].exists || !back.exists { break }
      back.tap()
    }
    tapSettingsRow("General")
    tapSettingsRow("Keyboard")
    let installed = settings.buttons["KEYBOARDS"].firstMatch
    XCTAssertTrue(installed.waitForExistence(timeout: 3))
    installed.tap()

    let keyboard = settings.cells.matching(NSPredicate(format: "label CONTAINS %@", "EvenPhrase"))
      .firstMatch
    if !keyboard.exists {
      let addKeyboard = settings.buttons["AddNewKeyboard"].firstMatch
      XCTAssertTrue(addKeyboard.waitForExistence(timeout: 3), settings.debugDescription)
      addKeyboard.tap()
      XCTAssertTrue(keyboard.waitForExistence(timeout: 5), settings.debugDescription)
      keyboard.tap()
    }
    XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
    keyboard.tap()

    let fullAccess = settings.switches["Allow Full Access"].firstMatch
    XCTAssertTrue(fullAccess.waitForExistence(timeout: 5), settings.debugDescription)
    let desiredValue = allowsFullAccess ? "1" : "0"
    if fullAccess.value as? String != desiredValue {
      fullAccess.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.5)).tap()
      if allowsFullAccess {
        let localAllow = settings.alerts.buttons["Allow"].firstMatch
        let systemAllow = springboard.alerts.buttons["Allow"].firstMatch
        if localAllow.waitForExistence(timeout: 2) {
          localAllow.tap()
        } else if systemAllow.waitForExistence(timeout: 2) {
          systemAllow.tap()
        }
      }
    }
    XCTAssertEqual(fullAccess.value as? String, desiredValue)
  }

  private func tapSettingsRow(_ title: String) {
    let row = settings.buttons[title].firstMatch
    let visibleBottom = settings.windows.firstMatch.frame.maxY - 96
    // Settings can report a row near its bottom overlay as hittable.
    for _ in 0..<5 where !row.isHittable || row.frame.maxY > visibleBottom {
      settings.swipeUp()
    }
    XCTAssertTrue(row.isHittable && row.frame.maxY <= visibleBottom, settings.debugDescription)
    row.tap()
  }

  private func selectKeyboard() {
    let microphone = host.buttons["keyboard-microphone"]
    if microphone.waitForExistence(timeout: 1) { return }

    let nextKeyboard = host.descendants(matching: .any).matching(
      NSPredicate(
        format: "label ==[c] %@ OR label ==[c] %@", "Next keyboard", "International"
      )
    ).firstMatch
    XCTAssertTrue(nextKeyboard.waitForExistence(timeout: 3), host.debugDescription)
    nextKeyboard.press(forDuration: 0.8)
    let keyboard = host.descendants(matching: .any).matching(
      NSPredicate(
        format: "label == %@", "EvenPhrase"
      )
    ).firstMatch
    XCTAssertTrue(keyboard.waitForExistence(timeout: 3), host.debugDescription)
    keyboard.tap()
    XCTAssertTrue(microphone.waitForExistence(timeout: 8), host.debugDescription)
  }

  private func attachScreen(_ name: String) {
    let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    screenshot.name = name
    screenshot.lifetime = .keepAlways
    add(screenshot)
  }
}
