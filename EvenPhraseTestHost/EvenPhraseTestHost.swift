import SwiftUI

@main
struct EvenPhraseTestHost: App {
  var body: some Scene {
    WindowGroup { HostView() }
  }
}

private struct HostView: View {
  @Environment(\.scenePhase) private var scenePhase
  @State private var inactiveTransitions = 0
  @State private var text = ""
  @State private var secondText = ""
  @State private var wholeNumber = ""
  @State private var decimalNumber = ""
  @State private var asciiNumber = ""

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("Keyboard Test Host")
        .font(.title.bold())
      Text("Inactive transitions \(inactiveTransitions)")
        .monospacedDigit()
        .accessibilityIdentifier("host-inactive-transitions")
      TextField("Type or record here", text: $text)
        .textFieldStyle(.roundedBorder)
        .accessibilityIdentifier("host-input")
      TextField("Second field", text: $secondText)
        .textFieldStyle(.roundedBorder)
        .accessibilityIdentifier("host-second-input")
      TextField("Whole number", text: $wholeNumber)
        .keyboardType(.numberPad)
        .textFieldStyle(.roundedBorder)
        .accessibilityIdentifier("host-whole-number")
      TextField("Decimal number", text: $decimalNumber)
        .keyboardType(.decimalPad)
        .textFieldStyle(.roundedBorder)
        .accessibilityIdentifier("host-decimal-number")
      TextField("Digits", text: $asciiNumber)
        .keyboardType(.asciiCapableNumberPad)
        .textFieldStyle(.roundedBorder)
        .accessibilityIdentifier("host-ascii-number")
      Spacer()
    }
    .padding()
    .onChange(of: scenePhase) { previous, current in
      if previous == .active, current != .active {
        inactiveTransitions += 1
      }
    }
  }
}
