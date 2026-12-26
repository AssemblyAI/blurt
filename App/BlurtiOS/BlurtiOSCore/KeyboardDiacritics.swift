package import CoreFoundation
package import UIKit

/// Pure accent, diacritic, and secondary character alternatives for long-press callouts.
package nonisolated enum KeyboardDiacritics {
  /// Lay the alternatives out toward the middle of the keyboard. If the row
  /// runs out of room, wrap its last choices to the other side of the key.
  package struct Menu {
    package let choices: [String]
    package let pitch: CGFloat
    package let offset: CGFloat

    package init?(choices: [String], center: CGFloat, availableWidth: CGFloat) {
      guard let base = choices.first, availableWidth.isFinite, availableWidth > 0, center.isFinite else {
        return nil
      }
      let count = CGFloat(choices.count)
      let preferred: CGFloat = choices.contains { $0.count > 1 } ? 58 : 34
      let room = max(center, availableWidth - center)
      // Apple puts ë and é immediately to the left of e.
      let outside: CGFloat = base.lowercased() == "e" && count > 2 ? 2 : 0
      let step = min(preferred, availableWidth / count, max(28, room / (count - outside - 0.5)))
      let width = count * step
      let leftward = center > availableWidth / 2
      let anchorOffset = (outside + 0.5) * step
      let start = leftward ? center - width + anchorOffset : center - anchorOffset
      let origin = min(max(0, start), availableWidth - width)
      let rawAnchor = (center - origin) / step
      let anchor = rawAnchor.isFinite ? min(choices.count - 1, max(0, Int(rawAnchor))) : 0
      let split = leftward ? anchor + 1 : choices.count - anchor
      let entries = choices[split...] + choices[..<split]
      self.choices = leftward ? Array(entries.reversed()) : Array(entries)
      pitch = step
      offset = origin + width / 2 - center
    }

    package func selection(at translation: CGFloat) -> Int {
      let index = (translation - offset) / pitch + CGFloat(choices.count) / 2
      guard index.isFinite else {
        return 0
      }
      return min(choices.count - 1, max(0, Int(index)))
    }
  }

  private static let lowercasedTable: [String: [String]] = [
    "a": ["a", "à", "á", "â", "ä", "ǎ", "æ", "ã", "å", "ā", "ă", "ą"],
    "c": ["c", "ç", "ć", "č"],
    "e": ["e", "è", "ê", "ě", "ẽ", "ē", "ė", "ę", "ë", "é"],
    "i": ["i", "ì", "į", "ī", "í", "ï", "î"],
    "l": ["l", "ł"],
    "n": ["n", "ñ", "ń"],
    "o": ["o", "ò", "ó", "ô", "ö", "ǒ", "œ", "ø", "õ", "ō", "ő"],
    "s": ["s", "ß", "ś", "š"],
    "u": ["u", "ū", "ú", "ù", "ü", "û"],
    "y": ["y", "ÿ"],
    "z": ["z", "ž", "ź", "ż"],
    "0": ["0", "°"],
    "-": ["-", "–", "—", "•"],
    "/": ["/", "\\"],
    "$": ["$", "€", "£", "¥", "₩", "¢", "₽"],
    "&": ["&", "§"],
    "\"": ["\"", "“", "”", "„", "«", "»"],
    ".": [".", "…"],
    "?": ["?", "¿"],
    "!": ["!", "¡"],
    "'": ["'", "’", "‘", "`"],
    "%": ["%", "‰"],
    "=": ["=", "≈", "≠"],
  ]

  private static let domainAlternatives = [".com", ".net", ".org", ".edu", ".io"]
  private static let dotDomainAlternatives = [".", ".com", ".net", ".org", ".edu", ".io"]

  package static func alternatives(
    for action: KeyboardAction,
    uppercased: Bool,
    field: UIKeyboardType = .default,
    page: KeyboardPage = .alphabetic
  ) -> [String] {
    switch action {
    case .urlDomain:
      return domainAlternatives

    case .character(let text):
      if text == ".", page == .alphabetic, field == .emailAddress || field == .webSearch {
        return dotDomainAlternatives
      }
      let key = text.lowercased()
      guard let entries = lowercasedTable[key] else {
        return []
      }
      guard uppercased else {
        return entries
      }
      return entries.map { $0 == "ß" ? "SS" : $0.uppercased() }

    default:
      return []
    }
  }
}
