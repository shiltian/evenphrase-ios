import Observation
import SwiftUI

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
  private static let waveformSampleCount = 7

  var phase = Phase.idle
  var microphoneEnabled = false
  var status: String?
  var preview: String?
  var audioLevels: [Float] = []
  var languages: Languages?
  var recovery: SettingsDestination?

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

struct DictationToolbarView: View {
  let toolbar: DictationToolbar
  @Environment(\.colorScheme) private var colorScheme
  private static let microphoneAccent = Color(red: 0.68, green: 0.74, blue: 0.98)

  var body: some View {
    HStack(spacing: 10) {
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

      DictationFeedbackView(toolbar: toolbar)

      Button {
        toolbar.onMicrophoneTap?()
      } label: {
        Group {
          if toolbar.phase == .starting {
            ProgressView().accessibilityHidden(true)
          } else {
            Image(systemName: toolbar.phase == .idle ? "mic.fill" : "stop.fill")
              .font(.system(size: toolbar.phase == .idle ? 24 : 18, weight: .semibold))
              .foregroundStyle(toolbar.phase == .idle ? Color.primary : Color.red)
          }
        }
        .frame(width: 56, height: 44)
        .contentShape(.capsule)
        .glassEffect(.regular.tint(tint).interactive(), in: .capsule)
      }
      .buttonStyle(.plain)
      .disabled(!toolbar.microphoneEnabled)
      .opacity(toolbar.microphoneEnabled ? 1 : 0.45)
      .accessibilityLabel(Text(microphoneLabel))
      .accessibilityIdentifier("keyboard-microphone")
    }
    .padding(.horizontal, 10)
    .frame(height: DictationToolbar.height)
  }

  private var tint: Color {
    switch toolbar.phase {
    case .idle, .starting:
      Self.microphoneAccent.opacity(colorScheme == .dark ? 0.34 : 0.55)
    case .listening, .finishing: .red.opacity(0.12)
    }
  }

  private var microphoneLabel: LocalizedStringResource {
    switch toolbar.phase {
    case .idle: "Dictate"
    case .starting: "Cancel microphone startup"
    case .listening: "Stop dictation"
    case .finishing: "Transcribing"
    }
  }

  private var menu: some View {
    Menu {
      if let recovery = toolbar.recovery {
        Link(destination: recovery.url) {
          Label {
            Text(recovery.actionTitle)
          } icon: {
            Image(systemName: "arrow.up.right.square")
          }
        }
      }
      Link(destination: SettingsDestination.homeURL) {
        Label("Open EvenPhrase", systemImage: "arrow.up.right.square")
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
      .font(.system(size: 18, weight: .semibold))
      .foregroundStyle(Color.secondary)
      .frame(width: 44, height: 44)
      .contentShape(.rect)
  }
}

private struct DictationFeedbackView: View {
  let toolbar: DictationToolbar

  var body: some View {
    let preview = toolbar.preview.flatMap { $0.isEmpty ? nil : $0 }
    VStack(spacing: 3) {
      if let preview {
        Text(preview)
          .font(.subheadline.weight(.medium))
          .foregroundStyle(.primary)
          .lineLimit(1)
          .truncationMode(.head)
          .accessibilityIdentifier("dictation-preview")
      }
      if let status = toolbar.status {
        HStack(spacing: 7) {
          if !toolbar.audioLevels.isEmpty {
            AudioLevelWaveform(levels: toolbar.audioLevels)
          }
          Text(status)
            .font(preview == nil ? .subheadline : .caption)
            .monospacedDigit()
            .foregroundStyle(preview == nil ? .primary : .secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .accessibilityIdentifier("dictation-status")
        }
      }
    }
    .frame(maxWidth: .infinity)
  }
}

private struct AudioLevelWaveform: View {
  let levels: [Float]
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    HStack(spacing: 2) {
      ForEach(levels.indices, id: \.self) { index in
        let recency = Double(index + 1) / Double(levels.count)
        Capsule()
          .fill(Color.indigo.opacity(0.45 + 0.55 * recency))
          .frame(width: 3, height: 3 + 12 * CGFloat(levels[index].squareRoot()))
      }
    }
    .frame(height: 15)
    .fixedSize(horizontal: true, vertical: false)
    .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: levels)
    .accessibilityHidden(true)
  }
}
