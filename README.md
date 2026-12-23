<img src="docs/images/evenphrase-icon.png" width="96" height="96" alt="EvenPhrase app icon">

# EvenPhrase

EvenPhrase is a bring-your-own-key dictation keyboard for iOS. Tap the microphone to speak, then tap Stop to insert the transcript in the current text field. Dictation runs in place after setup.

![EvenPhrase settings and the keyboard during dictation](docs/images/evenphrase-preview.png)

## Features

- Stream live dictation through Deepgram Nova-3 Multilingual, ElevenLabs Scribe v3 Live, OpenAI GPT-Live-Transcribe, or Soniox STT v6 Real-Time.
- Set preferred speech languages and vocabulary hints once for all models. Each model uses the languages it supports and falls back to Auto-detect when no hints apply.
- Turn on live transcript preview and configure the audio meter, dictation sounds, key sounds, and haptics.
- Record through the iPhone's microphone while Bluetooth headphones are connected, so they keep playing in high quality.
- Use the app and dictation controls in English, Simplified Chinese, or Spanish. Choose speech languages separately.
- Type offline with English QWERTY and dedicated keypads for number fields, including with Full Access disabled.

## Build from source

You need Xcode with the iOS 26 SDK or later. Development uses Xcode 27.2. EvenPhrase targets iOS 26 and later.

1. Open [EvenPhrase.xcodeproj](EvenPhrase.xcodeproj) and let Xcode resolve its Swift packages.
2. For a physical device, configure **Signing & Capabilities** for both **EvenPhrase** and **EvenPhraseKeyboard** with the same Apple Developer team and App Group. If your team uses different identifiers, update both bundle IDs and the shared group in [the entitlements](Shared/EvenPhrase.entitlements) and [VoiceSettings](Shared/VoiceSettings.swift).
3. Select a scheme and an iOS simulator or iPhone, then choose **Product → Run**.
   - **EvenPhrase** runs a Debug build with the debugger attached.
   - **EvenPhrase Local Release** runs an optimized Release build from your current checkout with the debugger disabled. Select your iPhone to install it directly from Xcode.

**Product → Test** and **Product → Analyze** use Debug in both schemes.

## Set up and dictate

1. In EvenPhrase, open **Keyboard Setup** and allow microphone access.
2. In iOS **Settings → General → Keyboard → Keyboards**, add **EvenPhrase** and enable **Allow Full Access** for dictation.
3. Choose a provider and model in EvenPhrase, then save a key in **API Key**. Set **Speech Languages** and **Vocabulary Hints** under **Dictation**. Open **Model Settings** for controls specific to the selected model.
4. In a supported text field in another app, switch to EvenPhrase using the globe key. Tap the mic to start and the stop square to insert the final text. The ellipsis menu lets you change speech languages or open EvenPhrase settings.

## Privacy

EvenPhrase sends audio and configured speech hints directly to the provider you choose. The provider handles billing and data retention under its own terms. EvenPhrase stores API keys in Keychain and holds audio and transcripts in memory during dictation. [Privacy Policy](PRIVACY.md)

## Development

| Directory | Contents |
| --- | --- |
| [EvenPhrase](EvenPhrase) | SwiftUI setup and settings app |
| [EvenPhraseKeyboard](EvenPhraseKeyboard) | Keyboard, microphone capture, and speech adapters |
| [Shared](Shared) | Model catalog, settings, and Keychain storage |
| [EvenPhraseTests](EvenPhraseTests) | Unit tests for speech requests, streaming, and dictation sessions |
| [EvenPhraseUITests](EvenPhraseUITests) | Integration tests with a separate test host |

Run **Product → Test** on an iOS simulator. Unit tests cover provider requests, streaming, and the dictation lifecycle. Integration tests exercise typing, capture, preview, insertion, cancellation, and menus using fixture keys and simulated provider responses. GitHub Actions builds the **EvenPhrase** scheme, runs the unit tests, and checks Swift formatting.

## License

EvenPhrase’s source code is licensed under the [MIT License](LICENSE).

The project uses the free KeyboardKit core, distributed as a closed-source binary through Swift Package Manager. KeyboardKit and its transitive dependencies remain subject to their upstream terms. [KeyboardKit FAQ](https://keyboardkit.com/faq)
