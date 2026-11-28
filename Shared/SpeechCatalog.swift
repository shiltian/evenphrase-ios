import Foundation

enum SpeechProvider: String, CaseIterable, Identifiable {
  case deepgram
  case elevenLabs = "elevenlabs"
  case soniox
  case openAI = "openai"

  static let alphabetical = allCases.sorted {
    $0.title.localizedStandardCompare($1.title) == .orderedAscending
  }

  var id: Self { self }

  var title: String {
    switch self {
    case .deepgram: "Deepgram"
    case .elevenLabs: "ElevenLabs"
    case .soniox: "Soniox"
    case .openAI: "OpenAI"
    }
  }

  var models: [SpeechModel] {
    let models: [SpeechModel] =
      switch self {
      case .deepgram:
        [
          SpeechModel(
            provider: self, id: "nova-3", title: "Nova-3 Multilingual",
            languages: SpeechLanguage.nova3, supportsAutoDetect: true, settingsKind: .nova3)
        ]
      case .elevenLabs:
        [
          SpeechModel(
            provider: self, id: "scribe_v3_live", title: "Scribe v3 Live",
            languages: SpeechLanguage.elevenLabs, supportsAutoDetect: true,
            settingsKind: .scribeV3Live)
        ]
      case .soniox:
        [
          SpeechModel(
            provider: self, id: "stt-rt-v6", title: "STT v6 Real-Time",
            languages: SpeechLanguage.soniox, supportsAutoDetect: true, settingsKind: .sonioxV6)
        ]
      case .openAI:
        [
          SpeechModel(
            provider: self, id: "gpt-live-transcribe", title: "GPT-Live-Transcribe",
            languages: SpeechLanguage.openAI, supportsAutoDetect: true,
            settingsKind: .gptLiveTranscribe)
        ]
      }
    return models.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
  }
}

struct SpeechModel: Identifiable, Equatable {
  enum SettingsKind {
    case nova3, scribeV3Live, sonioxV6, gptLiveTranscribe

    var supportsRecognitionContext: Bool { self != .nova3 }
  }

  let provider: SpeechProvider
  let id: String
  let title: String
  let languages: [SpeechLanguage]
  let supportsAutoDetect: Bool
  let settingsKind: SettingsKind

  var preferredSampleRate: Int? {
    switch settingsKind {
    case .scribeV3Live: 16_000
    case .gptLiveTranscribe: 24_000
    case .nova3, .sonioxV6: nil
    }
  }

  func languageSelection(matching ids: [String]) -> [SpeechLanguage] {
    let ids = Set(ids)
    let selected = languages.filter { ids.contains($0.id) }
    if selected.isEmpty, !supportsAutoDetect { return Array(languages.prefix(1)) }
    return selected
  }
}

struct SpeechSelection: Equatable {
  let provider: SpeechProvider
  let model: SpeechModel

  init(provider: SpeechProvider? = nil, modelID: String? = nil) {
    let selectedProvider = provider ?? SpeechProvider.alphabetical[0]
    let models = selectedProvider.models
    self.provider = selectedProvider
    // Every provider in the catalog offers at least one model.
    model = models.first { $0.id == modelID } ?? models[0]
  }
}

struct SpeechLanguage: Identifiable, Equatable {
  let id: String
  let hintCode: String
  private static let displayLocale = Locale(
    identifier: Bundle.main.preferredLocalizations.first ?? "en")

  var title: String {
    switch id {
    case "zh": String(localized: "Mandarin Chinese")
    case "yue": String(localized: "Cantonese")
    case "nl-BE": String(localized: "Flemish")
    default: Self.displayLocale.localizedString(forLanguageCode: id) ?? id
    }
  }

  var flag: String? { Self.flags[id] }

  var menuTitle: String {
    guard let flag else { return title }
    return "\(flag) \(title)"
  }

  private static let flags = [
    "af": "🇿🇦", "ar": "🇸🇦", "az": "🇦🇿", "be": "🇧🇾", "bg": "🇧🇬", "bn": "🇧🇩",
    "bs": "🇧🇦", "ca": "🇦🇩", "cs": "🇨🇿", "da": "🇩🇰", "de": "🇩🇪", "el": "🇬🇷",
    "en": "🇺🇸", "es": "🇪🇸", "et": "🇪🇪", "eu": "🇪🇸", "fa": "🇮🇷", "fi": "🇫🇮",
    "fr": "🇫🇷", "gl": "🇪🇸", "gu": "🇮🇳", "he": "🇮🇱", "hi": "🇮🇳", "hr": "🇭🇷",
    "hu": "🇭🇺", "id": "🇮🇩", "it": "🇮🇹", "ja": "🇯🇵", "kk": "🇰🇿", "kn": "🇮🇳",
    "ko": "🇰🇷", "lt": "🇱🇹", "lv": "🇱🇻", "mk": "🇲🇰", "ml": "🇮🇳", "mr": "🇮🇳",
    "ms": "🇲🇾", "nl": "🇳🇱", "nl-BE": "🇧🇪", "no": "🇳🇴", "pa": "🇮🇳", "pl": "🇵🇱",
    "pt": "🇵🇹", "ro": "🇷🇴", "ru": "🇷🇺", "sk": "🇸🇰", "sl": "🇸🇮", "sq": "🇦🇱",
    "sr": "🇷🇸", "sv": "🇸🇪", "sw": "🇹🇿", "ta": "🇮🇳", "te": "🇮🇳", "th": "🇹🇭",
    "tl": "🇵🇭", "tr": "🇹🇷", "uk": "🇺🇦", "ur": "🇵🇰", "vi": "🇻🇳", "xh": "🇿🇦",
    "yue": "🇭🇰", "zh": "🇨🇳", "zu": "🇿🇦",
    "am": "🇪🇹", "as": "🇮🇳", "ast": "🇪🇸", "ceb": "🇵🇭", "ga": "🇮🇪",
    "ha": "🇳🇬", "hy": "🇦🇲", "ig": "🇳🇬", "is": "🇮🇸", "jv": "🇮🇩",
    "ka": "🇬🇪", "kea": "🇨🇻", "km": "🇰🇭", "ky": "🇰🇬", "lb": "🇱🇺",
    "lg": "🇺🇬", "ln": "🇨🇩", "lo": "🇱🇦", "luo": "🇰🇪", "mi": "🇳🇿",
    "mn": "🇲🇳", "mt": "🇲🇹", "my": "🇲🇲", "ne": "🇳🇵", "nso": "🇿🇦",
    "ny": "🇲🇼", "oc": "🇫🇷", "or": "🇮🇳", "ps": "🇦🇫", "sd": "🇵🇰",
    "si": "🇱🇰", "sn": "🇿🇼", "so": "🇸🇴", "tg": "🇹🇯", "umb": "🇦🇴",
    "uz": "🇺🇿", "wo": "🇸🇳",
    "cy": "\u{1F3F4}\u{E0067}\u{E0062}\u{E0077}\u{E006C}\u{E0073}\u{E007F}",
  ]

  static let nova3 = catalog(
    """
    af ar be bn bs bg ca yue zh hr cs da nl en et fi nl-BE fr gl de el gu he hi hu id it ja kn ko
    lv lt mk ms mr no fa pl pt ro ru sr sk sl es sv tl ta te th tr uk vi xh zu
    """, hintCodes: ["yue": "zh-HK"])

  static let elevenLabs = catalog(
    """
    af am ar as ast az be bg bn bs ca ceb cs cy da de el en es et fa ff fi fr ga gl gu ha he hi
    hr hu hy id ig is it ja jv ka kea kk km kn ko ku ky lb lg ln lo lt luo lv mi mk ml mn mr ms mt
    my ne nl no nso ny oc or pa pl ps pt ro ru sd si sk sl sn so sr sv sw ta te tg th tl tr uk umb
    ur uz vi wo xh yue zh zu
    """, hintCodes: ["tl": "fil"])

  static let soniox = catalog(
    """
    af sq ar az eu be bn bs bg ca zh hr cs da nl en et fi fr gl de el gu he hi hu id it ja kn kk ko
    lv lt mk ms ml mr no fa pl pt pa ro ru sr sk sl es sw sv tl ta te th tr uk ur vi cy
    """)

  // OpenAI publishes accepted code formats and examples. Offer common hints using those formats.
  static let openAI = catalog(
    """
    ar bn bg yue zh ca hr cs da nl en fi fr de el he hi hu id it ja ko ms no fa pl pt ro ru
    sk es sv ta th tr uk ur vi
    """, hintCodes: ["zh": "cmn"])

  static let all: [SpeechLanguage] = {
    var seen = Set<String>()
    return SpeechProvider.allCases.flatMap(\.models).flatMap(\.languages)
      .filter { seen.insert($0.id).inserted }
      .sorted(by: titleOrder)
  }()

  private static func catalog(_ codes: String, hintCodes: [String: String] = [:])
    -> [SpeechLanguage]
  {
    codes.split(whereSeparator: \.isWhitespace).map { code in
      let id = String(code)
      return SpeechLanguage(id: id, hintCode: hintCodes[id] ?? id)
    }
    .sorted(by: titleOrder)
  }

  private static func titleOrder(_ left: SpeechLanguage, _ right: SpeechLanguage) -> Bool {
    left.title.compare(right.title, locale: displayLocale) == .orderedAscending
  }
}

extension Array where Element == SpeechLanguage {
  var summary: String {
    switch count {
    case 0: String(localized: "Auto-detect")
    case 1: self[0].title
    case 2:
      String(
        localized: "\(self[0].title) + \(self[1].title)", comment: "Two selected speech languages.")
    default:
      String(localized: "\(count) languages", comment: "Number of selected speech languages.")
    }
  }
}

enum OpenAITranscriptionDelay: String, CaseIterable, Identifiable {
  case automatic, minimal, low, medium, high, xhigh

  var id: Self { self }

  var title: LocalizedStringResource {
    switch self {
    case .automatic: "Provider Default"
    case .minimal: "Minimal"
    case .low: "Low"
    case .medium: "Medium"
    case .high: "High"
    case .xhigh: "Extra High"
    }
  }
}

enum OpenAINoiseReduction: String, CaseIterable, Identifiable {
  case automatic, off
  case nearField = "near_field"
  case farField = "far_field"

  static let defaultStrength = 1.0
  static let strengthRange = 0.0...1.0

  var id: Self { self }

  var title: LocalizedStringResource {
    switch self {
    case .automatic: "Provider Default"
    case .off: "Off"
    case .nearField: "Near Field"
    case .farField: "Far Field"
    }
  }
}

struct DeepgramFormattingOptions {
  let smartFormatting: Bool
  let automaticPunctuation: Bool
  let spokenPunctuation: Bool
  let numerals: Bool
  let profanityFilter: Bool

  var punctuationEnabled: Bool { smartFormatting || automaticPunctuation }
}

enum SpeechModelOptions {
  case nova3(DeepgramFormattingOptions)
  case scribeV3Live
  case sonioxV6(strictLanguageHints: Bool)
  case gptLiveTranscribe(
    delay: OpenAITranscriptionDelay, noiseReduction: OpenAINoiseReduction, strength: Double)
}

struct DictationOptions {
  let languageHints: [String]
  let vocabulary: [String]
  let recognitionContext: String
  let livePreview: Bool
  let modelOptions: SpeechModelOptions
}
