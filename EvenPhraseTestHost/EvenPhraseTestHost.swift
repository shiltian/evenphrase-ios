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
