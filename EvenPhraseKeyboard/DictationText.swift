import UIKit

enum DictationText {
  // Spacing suits prose. Addresses and numbers keep the transcript exactly as recognized.
  static func addsSpaces(for keyboardType: UIKeyboardType?) -> Bool {
    switch keyboardType ?? .default {
    case .URL, .emailAddress, .phonePad, .numberPad, .decimalPad, .asciiCapableNumberPad: false
    default: true
    }
  }

  static func forInsertion(
    _ transcript: String, before: String?, after: String?, selection: String?
  ) -> String {
    guard selection?.isEmpty != false, let first = transcript.first, let last = transcript.last
    else {
      return transcript
    }

    let left = before?.last
    let right = after?.first
    // A cursor inside a word and an explicit selection both permit literal insertion.
    if isSpacedWord(left), isSpacedWord(right) { return transcript }

    let prefix = needsSpace(after: left, before: first) ? " " : ""
    let suffix = needsSpace(after: last, before: right) ? " " : ""
    return prefix + transcript + suffix
  }

  static func joiningSegments(_ segments: [String]) -> String {
    var text = ""
    for segment in segments {
      guard let first = segment.first else { continue }
      if let last = text.last, !(isUnspaced(last) && isUnspaced(first)) {
        text.append(" ")
      }
      text += segment
    }
    return text
  }

  private static let unspacedScripts = try! NSRegularExpression(
    pattern: #"[\p{Han}\p{Hiragana}\p{Katakana}\p{Thai}\p{Lao}\p{Khmer}\p{Myanmar}]"#
  )

  private static func isSpacedWord(_ character: Character?) -> Bool {
    guard let character, character.isLetter || character.isNumber else { return false }
    return !isUnspaced(character)
  }

  private static func isUnspaced(_ character: Character) -> Bool {
    if "、。！？：；（）《》〈〉「」『』【】，".contains(character) { return true }
    let text = String(character)
    return unspacedScripts.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
  }

  private static func needsSpace(after left: Character?, before right: Character?) -> Bool {
    guard let left, isSpacedWord(right) else { return false }
    return isSpacedWord(left) || ".!?,:;)]}»”".contains(left)
  }
}
