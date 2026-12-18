/// Index the phone's existing supplementary lexicon once per refresh.
/// Only offer a text replacement for its exact shortcut, never a prefix.
struct KeyboardVocabulary {
  private var names: Set<String> = []
  private var byPrefix: [String: [String]] = [:]
  private var shortcuts: [String: String] = [:]

  init(_ entries: [LexiconEntry] = []) {
    for entry in entries {
      let key = entry.userInput.lowercased()
      let value = entry.documentText
      guard !key.isEmpty, !value.isEmpty else { continue }
      if entry.isName {
        guard value.allSatisfy(\.isLetter), value.first?.isUppercase == true else { continue }
        names.insert(key)
        byPrefix[String(key.prefix(3)), default: []].append(value)
      } else if !value.contains(where: \.isNewline), value.last?.isWhitespace == false {
        shortcuts[key] = value
      }
    }
  }

  func contains(_ key: String) -> Bool { names.contains(key) }

  func shortcut(_ key: String) -> String? { shortcuts[key] }

  func completion(_ key: String) -> String? {
    guard key.count >= 3 else {
      return nil
    }
    return byPrefix[String(key.prefix(3))]?.first { name in
      name.count > key.count && name.lowercased().hasPrefix(key)
    }
  }
}
