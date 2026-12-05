import Observation
import SwiftUI
import UIKit

@MainActor
@Observable
final class DictationToolbar {
  enum Phase {
    case idle, starting, listening, finishing
  }

  struct Languages: Equatable {
    let model: SpeechModel
    let preferred: [SpeechLanguage]
  }

  static let height: CGFloat = 50
  // A countdown appears this close to the recording limit.
  static let countdownSeconds = 10
  fileprivate static let waveformSampleCount = 24

  var phase = Phase.idle
  var microphoneEnabled = false
  // A setup problem or the last dictation's outcome, shown while idle.
  var issue: DictationIssue?
  var preview: String?
  var showsAudioLevel = true
  var audioLevels: [Float] = []
  // Seconds of audio sent to the provider, for VoiceOver. Nil until audio reaches the provider.
  var elapsedSeconds: Int?
  var remainingSeconds: Int?
  var languages: Languages?

  @ObservationIgnored var onMicrophoneTap: (() -> Void)?
  @ObservationIgnored var onCancel: (() -> Void)?
  @ObservationIgnored var onLanguageChange: ((SpeechLanguage?, SpeechModel) -> Void)?

  func appendAudioLevel(_ level: Float) {
    var levels = audioLevels
    if levels.isEmpty {
      levels = Array(repeating: 0, count: Self.waveformSampleCount)
    }
    levels.removeFirst()
    levels.append(level)
    audioLevels = levels
  }
}

// Colors from the app icon's periwinkle stroke and navy background.
private enum Palette {
  static let accent = Color(red: 0xAE / 255, green: 0xBD / 255, blue: 0xFB / 255)
  static let onAccent = Color(red: 0x1D / 255, green: 0x25 / 255, blue: 0x4E / 255)
  // Periwinkle lacks contrast on the light keyboard, so text and the waveform use a deeper shade.
  static let ink = Color(
    UIColor { traits in
      traits.userInterfaceStyle == .dark
        ? UIColor(red: 0xAE / 255, green: 0xBD / 255, blue: 0xFB / 255, alpha: 1)
        : UIColor(red: 0x3B / 255, green: 0x48 / 255, blue: 0xA6 / 255, alpha: 1)
    })
}

struct DictationToolbarView: View {
  let toolbar: DictationToolbar

  var body: some View {
    HStack(spacing: 6) {
      ZStack {
        if toolbar.phase == .idle {
          menu
        } else {
          Button {
            toolbar.onCancel?()
          } label: {
            secondaryControl("xmark")
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Cancel dictation")
          .accessibilityIdentifier("keyboard-cancel")
        }
      }
      .frame(width: 44)

      DictationFeedbackView(toolbar: toolbar)

      microphoneButton
    }
    .padding(.horizontal, 8)
    .frame(height: DictationToolbar.height)
    .animation(.easeInOut(duration: 0.2), value: toolbar.phase)
  }

  private var microphoneButton: some View {
    let active = toolbar.phase != .idle || toolbar.microphoneEnabled
    return Button {
      toolbar.onMicrophoneTap?()
    } label: {
      Group {
        switch toolbar.phase {
        case .idle:
          Image(systemName: "mic.fill")
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(active ? Palette.onAccent : Color.secondary)
        case .starting, .finishing:
          ProgressView()
            .tint(Palette.onAccent)
            .accessibilityHidden(true)
        case .listening:
          Image(systemName: "stop.fill")
            .font(.system(size: 16, weight: .bold))
            .foregroundStyle(Palette.onAccent)
        }
      }
      .frame(width: 56, height: 44)
      .contentShape(.capsule)
      .glassEffect(
        active ? .regular.tint(Palette.accent).interactive() : .regular, in: .capsule)
    }
    .buttonStyle(.plain)
    .disabled(!toolbar.microphoneEnabled)
    .accessibilityLabel(Text(microphoneLabel))
    .accessibilityValue(Text(microphoneValue))
    .accessibilityIdentifier("keyboard-microphone")
  }

  private var microphoneLabel: LocalizedStringResource {
    switch toolbar.phase {
    case .idle: "Dictate"
    case .starting: "Cancel microphone startup"
    case .listening: "Stop dictation"
    case .finishing: "Transcribing"
    }
  }

  // VoiceOver hears how long dictation has run in place of the waveform.
  private var microphoneValue: String {
    guard toolbar.phase == .listening, let seconds = toolbar.elapsedSeconds else { return "" }
    return Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond))
  }

  private var menu: some View {
    Menu {
      if let recovery = toolbar.issue?.settingsDestination {
        Link(destination: recovery.url) {
          Label {
            Text(recovery.actionTitle)
          } icon: {
            Image(systemName: "arrow.up.forward.app")
          }
        }
      }
      Link(destination: SettingsDestination.homeURL) {
        Label("Open EvenPhrase", systemImage: "arrow.up.forward.app")
      }
      if let languages = toolbar.languages {
        Divider()
        languageMenu(languages)
      }
    } label: {
      secondaryControl("ellipsis")
    }
    .tint(.primary)
    .accessibilityLabel("Dictation Settings")
    .accessibilityIdentifier("keyboard-menu")
  }

  @ViewBuilder
  private func languageMenu(_ languages: DictationToolbar.Languages) -> some View {
    let selected = languages.model.languageSelection(matching: languages.preferred.map(\.id))
    if languages.model.supportsAutoDetect {
      let autoDetectSelected = languages.preferred.isEmpty
      let usesFallback = selected.isEmpty && !autoDetectSelected
      Section {
        let title = usesFallback ? Text("Clear Saved Languages") : Text("Auto-detect")
        languageButton(title, selected: autoDetectSelected) {
          toolbar.onLanguageChange?(nil, languages.model)
        }
      } header: {
        if usesFallback { Text("Using Auto-detect for This Model") }
      }
    }
    ForEach(selected) { language in
      languageButton(Text(language.menuTitle), selected: true) {
        toolbar.onLanguageChange?(language, languages.model)
      }
      .disabled(selected.count == 1 && !languages.model.supportsAutoDetect)
    }
    let available = languages.model.languages.filter { !selected.contains($0) }
    if !available.isEmpty {
      Menu("Add Languages", systemImage: "globe") {
        ForEach(available) { language in
          Button(language.menuTitle) { toolbar.onLanguageChange?(language, languages.model) }
        }
      }
    }
  }

  private func languageButton(_ title: Text, selected: Bool, action: @escaping () -> Void)
    -> some View
  {
    Button(action: action) {
      if selected {
        Label {
          title
        } icon: {
          Image(systemName: "checkmark")
        }
      } else {
        title
      }
    }
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  private func secondaryControl(_ symbol: String) -> some View {
    Image(systemName: symbol)
      .font(.system(size: 17, weight: .medium))
      .foregroundStyle(Color.secondary)
      .frame(width: 44, height: 44)
      .contentShape(.rect)
  }
}

// The toolbar center shows what the user said or a calm sign of listening. Status words, timers,
// and provider details stay out of it.
private struct DictationFeedbackView: View {
  let toolbar: DictationToolbar

  var body: some View {
    HStack(spacing: 10) {
      content
        .transition(.opacity)
      if let remaining = toolbar.remainingSeconds {
        Countdown(seconds: remaining)
          .transition(.opacity)
      }
    }
    .frame(maxWidth: .infinity)
  }

  @ViewBuilder
  private var content: some View {
    let preview = toolbar.preview.flatMap { $0.isEmpty ? nil : $0 }
    switch toolbar.phase {
    case .idle:
      if let issue = toolbar.issue { IssueMessage(issue: issue) }
    case .starting:
      if toolbar.showsAudioLevel { Waveform(levels: []).opacity(0.5) }
    case .listening:
      if let preview {
        TranscriptPreview(text: preview)
      } else if toolbar.showsAudioLevel {
        Waveform(levels: toolbar.audioLevels)
      } else {
        Text("Listening")
          .font(.subheadline)
          .foregroundStyle(.secondary)
      }
    case .finishing:
      if let preview { TranscriptPreview(text: preview).modifier(Pending()) }
    }
  }
}

private struct IssueMessage: View {
  let issue: DictationIssue

  var body: some View {
    if let destination = issue.settingsDestination {
      Link(destination: destination.url) {
        HStack(spacing: 3) {
          Text(issue.message)
          Image(systemName: "chevron.forward")
            .font(.footnote.weight(.semibold))
            .accessibilityHidden(true)
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(Palette.ink)
        .multilineTextAlignment(.center)
        .lineLimit(2)
        .minimumScaleFactor(0.85)
        .frame(minHeight: 44)
        .contentShape(.rect)
      }
      .accessibilityIdentifier("dictation-status")
    } else {
      Text(issue.message)
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .lineLimit(2)
        .minimumScaleFactor(0.85)
        .accessibilityIdentifier("dictation-status")
    }
  }
}

// One line of the live transcript. When it overflows, the newest words stay visible and the
// oldest fade out at the leading edge.
private struct TranscriptPreview: View {
  let text: String

  var body: some View {
    ViewThatFits(in: .horizontal) {
      line
      line
        .frame(maxWidth: .infinity, alignment: .trailing)
        .clipped()
        .mask {
          LinearGradient(
            stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.18)],
            startPoint: .leading, endPoint: .trailing)
        }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: text))
    .accessibilityIdentifier("dictation-preview")
  }

  private var line: some View {
    Text(verbatim: text)
      .font(.body)
      .foregroundStyle(.primary)
      .lineLimit(1)
      .fixedSize()
  }
}

// Dims the transcript and lets it breathe while the provider finishes.
private struct Pending: ViewModifier {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func body(content: Content) -> some View {
    if reduceMotion {
      content.opacity(0.5)
    } else {
      content.phaseAnimator([false, true]) { view, dimmed in
        view.opacity(dimmed ? 0.3 : 0.7)
      } animation: { _ in
        .easeInOut(duration: 0.8)
      }
    }
  }
}

private struct Countdown: View {
  let seconds: Int

  var body: some View {
    Text(Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond)))
      .font(.subheadline.weight(.medium))
      .monospacedDigit()
      .foregroundStyle(.secondary)
      .accessibilityLabel("Time Left")
      .accessibilityValue(
        Text(Duration.seconds(seconds).formatted(.units(allowed: [.seconds], width: .wide)))
      )
      .accessibilityIdentifier("dictation-countdown")
  }
}

private struct Waveform: View {
  // Oldest first. Missing samples draw as dots.
  let levels: [Float]
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let count = DictationToolbar.waveformSampleCount
    let offset = count - levels.count
    HStack(spacing: 3) {
      ForEach(0..<count, id: \.self) { index in
        let level = index >= offset ? levels[index - offset] : 0
        Capsule()
          .fill(Palette.ink.opacity(0.3 + 0.7 * Double(index + 1) / Double(count)))
          .frame(width: 3, height: 3 + 21 * CGFloat(level.squareRoot()))
      }
    }
    .frame(height: 24)
    .fixedSize(horizontal: true, vertical: false)
    .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: levels)
    .accessibilityHidden(true)
  }
}
