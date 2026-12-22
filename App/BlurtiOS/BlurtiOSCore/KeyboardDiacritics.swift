/// Pure accent, diacritic, and secondary character alternatives for long-press callouts.
package nonisolated enum KeyboardDiacritics {
  private static let lowercasedTable: [String: [String]] = [
    "a": ["a", "à", "á", "â", "ä", "æ", "ã", "å", "ā"],
    "c": ["c", "ç", "ć", "č"],
    "e": ["e", "è", "é", "ê", "ë", "ē", "ė", "ę"],
    "i": ["i", "ì", "į", "ī", "í", "ï", "î"],
    "l": ["l", "ł"],
    "n": ["n", "ñ", "ń"],
    "o": ["o", "õ", "ō", "ø", "œ", "ó", "ò", "ö", "ô"],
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

  package static func alternatives(for action: KeyboardAction, uppercased: Bool) -> [String] {
    switch action {
    case .urlDomain:
      return domainAlternatives

    case .character(let text):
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
