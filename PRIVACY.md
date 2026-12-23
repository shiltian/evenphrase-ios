# EvenPhrase Privacy Policy

Effective November 28, 2026

This policy covers the EvenPhrase iOS app and keyboard extension, developed by Shilei Tian. EvenPhrase uses an API key from your account with the speech provider you choose. You manage that account and pay the provider directly.

## Microphone and keyboard access

EvenPhrase starts microphone capture when you tap its Dictate button. Dictation requires microphone permission and **Allow Full Access** for the keyboard. Full Access lets the keyboard read your EvenPhrase settings and connect to your speech provider. You can type with EvenPhrase while Full Access is off.

EvenPhrase keeps audio and transcription results in memory during a dictation session and discards those buffers when the session ends. The app keeps no recording or transcript history.

The keyboard processes typed text, the text near the cursor, and any selection on your device to handle typing and insert dictation into the right place. When EvenPhrase inserts a transcript, the receiving app handles that text according to its own privacy practices.

## Speech providers

When you save an API key, EvenPhrase asks you to authorize sending dictation data to that provider. After you tap Dictate, the keyboard sends audio, the selected model and request options, and any applicable language, vocabulary, or context hints directly to the authorized provider over an encrypted connection. Your key authenticates the request. The provider also receives ordinary connection and usage information, such as your IP address and request duration.

EvenPhrase has no account server or dictation gateway. The developer receives no audio, transcripts, or API keys from these requests. The provider processes the request under its API terms and published privacy and security commitments. Its data retention and model-training practices depend on the service and your account settings.

- **Deepgram** documents that its default API settings can retain audio and transcripts for model improvement. Deepgram offers opt-out controls. [Deepgram API data practices](https://developers.deepgram.com/trust-security/your-data)
- **ElevenLabs** documents that it retains API data by default to improve services, troubleshoot, and maintain security. [ElevenLabs API data retention](https://elevenlabs.io/docs/eleven-api/resources/zero-retention-mode)
- **Soniox** says its streaming API processes audio and transcripts without storing them after the request. Soniox can retain usage and diagnostic metadata for operations and billing. [Soniox security and privacy](https://docs.soniox.com/security-and-privacy)
- **OpenAI** says it uses API content for training only if you opt in. Its Realtime API can retain abuse-monitoring logs under the data controls that apply to your account. [OpenAI API data controls](https://developers.openai.com/api/docs/guides/your-data)

## Data stored on your device

EvenPhrase stores your provider and model choices, permissions for using saved keys, keyboard settings, and speech hints in app storage shared with the keyboard extension. It stores your API keys in the iOS Keychain on your device. Settings and keys are kept so you can use them again. The keyboard's microphone page also stores an identifier for the iPhone's built-in microphone, so it can record through the iPhone while Bluetooth headphones are connected. The identifier is generated on your device for that page and is never sent anywhere.

## Diagnostics

EvenPhrase has no developer-operated analytics or advertising service. The keyboard uses the KeyboardKit library. Its publisher describes possible collection of anonymous usage, performance, and crash data to improve the library. Apple may also share app diagnostics with the developer according to your analytics sharing choices. [KeyboardKit privacy policy](https://keyboardkit.com/privacy) · [Apple diagnostic sharing](https://developer.apple.com/documentation/xcode/acquiring-crash-reports-and-diagnostic-logs)

## Your choices and deletion

- **Stop future dictation requests.** In EvenPhrase, select the provider, open **API Key**, and choose **Remove API Key**. This deletes the saved key and clears EvenPhrase’s permission to use that provider. You can also revoke the key in the provider’s console.
- **Turn off access.** Revoke microphone permission in iOS **Settings → Privacy & Security → Microphone**. You can turn off **Allow Full Access** in **Settings → General → Keyboard → Keyboards → EvenPhrase**.
- **Clear local settings.** Edit or clear your saved speech hints in EvenPhrase. To remove the app’s saved preferences from the device, delete the app. Use **Remove API Key** for each saved provider before deleting EvenPhrase.
- **Manage copies of dictation data.** For data held by your provider, use its account controls or contact it directly to request deletion. To delete a transcript after insertion, use the receiving app’s controls.

## Contact

For privacy questions or requests about information you shared with the developer, use the EvenPhrase issue tracker. GitHub issues are public. Keep the issue general and ask for a private follow-up if your request involves personal information. The developer uses the information you choose to share to respond to your request. [EvenPhrase issue tracker](https://github.com/shiltian/evenphrase-ios/issues)
