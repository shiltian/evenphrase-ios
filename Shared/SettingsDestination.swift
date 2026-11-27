import Foundation

enum SettingsDestination: Hashable {
    case keyboardSetup
    case apiKey(SpeechProvider)

    static let homeURL = URL(string: "evenphrase://settings")!

    init?(url: URL) {
        guard url.scheme == Self.homeURL.scheme, url.host == Self.homeURL.host else { return nil }
        if url.path == "/keyboard" {
            self = .keyboardSetup
            return
        }
        let path = url.pathComponents
        guard path.count == 3, path[1] == "api-key",
              let provider = SpeechProvider(rawValue: path[2]) else { return nil }
        self = .apiKey(provider)
    }

    var url: URL {
        switch self {
        case .keyboardSetup: Self.homeURL.appending(path: "keyboard")
        case .apiKey(let provider): Self.homeURL.appending(path: "api-key").appending(path: provider.rawValue)
        }
    }

    var actionTitle: String {
        switch self {
        case .keyboardSetup: "Open Keyboard Setup"
        case .apiKey(let provider): "Open \(provider.title) API Key"
        }
    }
}
