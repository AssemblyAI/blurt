// mutate-not-target: its three mutants are equivalent: a blank line, and which tab or space splits a line that has one.
/// Unambiguous proper nouns, brands, accented loanwords, and two-word proper-noun
/// phrases loaded from `NextWord/truecase.txt` (curated from AOSP LatinIME, SCOWL,
/// `UD_English-EWT`, and `SODA` by `evals/keyboard-usage/training/piece_lists_curate.py`).
nonisolated struct KeyboardProperNouns: Sendable {
  static let empty = Self(contents: "")

  private let spellings: [String: String]
  private let phrases: [String: String]
  /// First words of multi-word proper-noun phrases (lowercase), used to keep
  /// `previous` eligible for phrase capitalization even when the word is also in Contacts.
  let phraseStarts: Set<String>

  init(contents: String) {
    var single: [String: String] = [:]
    var multi: [String: String] = [:]
    var starts: Set<String> = []
    for line in contents.split(separator: "\n", omittingEmptySubsequences: true) {
      let key: String
      let canonical: String
      if let tab = line.firstIndex(of: "\t") {
        key = String(line[..<tab])
        canonical = String(line[line.index(after: tab)...])
      } else {
        canonical = String(line)
        key = canonical.lowercased()
      }
      if let space = key.firstIndex(of: " ") {
        multi[key] = canonical
        starts.insert(String(key[..<space]))
      } else {
        single[key] = canonical
      }
    }
    spellings = single
    phrases = multi
    phraseStarts = starts
  }

  /// Returns the canonical spelling for a lowercase ASCII key, automatically
  /// preserving capitalization on `'s` possessives of known proper nouns.
  func canonical(for key: String) -> String? {
    if let exact = spellings[key] {
      return exact
    }
    if key.hasSuffix("'s"), let base = spellings[String(key.dropLast(2))] {
      return base + "'s"
    }
    return nil
  }

  /// Returns the canonical spelling for a two-word proper-noun phrase, if any.
  func phrase(first: String, second: String) -> String? {
    phrases[first + " " + second]
  }
}
