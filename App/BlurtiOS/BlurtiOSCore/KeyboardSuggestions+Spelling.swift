import UIKit

extension KeyboardSuggestions {
  struct Input: Equatable {
    let document: UUID
    let word: String
    let prefix: String
    let context: String
    let recent: [String]
    let after: String
    let straightQuotes: Bool
    let capitalization: UITextAutocapitalizationType

    /// Format before ranking so straight and curly variants share one slot.
    func formatted(_ candidate: String) -> String {
      let from = straightQuotes ? "’" : "'"
      let text =
        candidate.contains(from)
        ? candidate.replacingOccurrences(of: from, with: straightQuotes ? "'" : "’") : candidate
      // Between words there is no typed letter to carry the field's case.
      if word.isEmpty, capitalization == .allCharacters {
        return text.uppercased()
      }
      let initialCapital = word.first?.isUppercase ?? (capitalization == .words)
      return initialCapital ? text.prefix(1).uppercased() + text.dropFirst() : text
    }
  }

  /// Leave spelling guesses behind both literal continuations unless a
  /// correction or saved term already owns the middle slot.
  static func ranked(_ input: Input, preferred: String?, guesses: [String], completions: [String]) -> [String] {
    var words = [input.word]
    if let preferred { words.append(preferred) }
    let alternatives = preferred == nil ? guesses : []
    for option in completions + alternatives {
      let candidate = input.formatted(option)
      guard !words.contains(where: { $0.caseInsensitiveCompare(candidate) == .orderedSame }),
        !candidate.contains(where: \.isWhitespace)
      else { continue }
      words.append(candidate)
      if words.count == 3 { break }
    }
    return words
  }

  /// UIKit accepts “Florences”, but flags “florences” and ranks “Florence”
  /// above “Florence's”. Keep literal names like “Frances” when offered.
  static func namePossessive(for word: String, guesses: [String], lowercase: (String) -> [String]) -> String? {
    guard word.last == "s", word.count >= 4, word.allSatisfy(\.isLetter) else {
      return nil
    }
    let key = word.lowercased()
    let options = word == key ? guesses : lowercase(key)
    guard !options.isEmpty, !options.contains(where: { $0.lowercased() == key }) else {
      return nil
    }
    let name = key.dropLast().capitalized
    // For a capitalized spelling UIKit accepts, require the base name
    // and its possessive together. A lone or distant guess can change
    // a person's actual name to a different name.
    let leading = options.prefix(2)
    if word != key, guesses.isEmpty, !leading.contains(name) {
      return nil
    }
    return leading.first { $0 == name + "'s" || $0 == name + "’s" }
  }

  /// A hyphenation of the exact letters can outrank the intended spelling
  /// ("a-dress" before "address"). Consider only the next, close spelling.
  static func preferredAlternative(
    _ word: String, guesses: [String], completions: [String], capitalized: () -> [String]
  ) -> String? {
    guard let first = guesses.first?.lowercased() else {
      return nil
    }
    if first.contains("-"), first.filter(\.isLetter) == word,
      let next = guesses.dropFirst().first, next.count == word.count + 1,
      isCloseCorrection(word, next.lowercased())
    {
      return next
    }
    // The lowercase dictionary can omit proper nouns (thsi → this / Thai).
    // Only consult the capitalized spelling for a final transposition with no
    // literal continuations. Prefer a single adjacent key over swapping two.
    guard completions.isEmpty, word.count >= 4, word.count == first.count,
      word.dropLast(2) == first.dropLast(2), word.suffix(2).reversed().elementsEqual(first.suffix(2)),
      let alternate = capitalized().dropFirst().first, alternate.first?.isUppercase == true,
      EnglishPredictions.adjacentSubstitution(word, alternate.lowercased())
    else {
      return nil
    }
    return alternate
  }

  /// A repeated letter inside an otherwise complete word (comming → coming)
  /// carries more evidence than a dropped letter at the end of a fragment.
  static func removesDuplicate(_ word: String, to guess: String) -> Bool {
    guard word.count == guess.count + 1, guess.allSatisfy(\.isLetter) else {
      return false
    }
    let common = zip(word, guess).prefix(while: ==).count
    let tail = word.dropFirst(common)
    return tail.count >= 3 && word.prefix(common).last == tail.first && tail.dropFirst() == guess.dropFirst(common)
  }

  static func isCloseCorrection(_ word: String, _ guess: String) -> Bool {
    // For a system spelling guess, the apostrophe must be the only change.
    if guess.contains("'") || guess.contains("’") {
      let bare = guess.filter { $0 != "'" && $0 != "’" }
      return word.count >= 3 && guess.count == word.count + 1 && bare == word
    }
    guard !guess.hasPrefix(word), word.count >= 3, guess.allSatisfy(\.isLetter) else {
      return false
    }
    let source = Array(word.lowercased())
    let target = Array(guess.lowercased())
    let index = zip(source, target).prefix(while: ==).count
    let left = source[index...]
    let right = target[index...]
    if left.count != right.count {
      return index > 0 && (left.dropFirst().elementsEqual(right) || right.dropFirst().elementsEqual(left))
    }
    if left.dropFirst().elementsEqual(right.dropFirst()) {
      return word.count >= 4
        && (index > 0 || EnglishPredictions.adjacentSubstitution(word.lowercased(), guess.lowercased()))
    }
    return left.count >= 2 && left.prefix(2).reversed().elementsEqual(right.prefix(2))
      && left.dropFirst(2).elementsEqual(right.dropFirst(2))
  }

  func contextualCorrection(_ input: Input, key: String, guesses: [String], completions: [String]) -> String? {
    let capital = input.word.first?.isUppercase == true
    if key.count >= 4,
      let previous = input.recent.last(where: { name in
        guard name.first?.isUppercase == true else {
          return false
        }
        return key == name.lowercased() || (capital && Self.isCloseCorrection(key, name.lowercased()))
      })
    {
      return previous
    }
    guard !input.prefix.isEmpty || key.contains("'") || (capital && key.count >= 5),
      !EnglishUsage.shared.isFragment(key, after: input.prefix, first: completions.first)
    else {
      return nil
    }
    // Keep a final transposition with a title-case alternative on the UIKit path.
    if let first = guesses.first?.lowercased(), key.count == 4, first.dropLast(2) == key.dropLast(2),
      first.suffix(2).reversed().elementsEqual(key.suffix(2))
    {
      return nil
    }
    let fragment = completions.first?.lowercased().hasPrefix(key) == true
    var spelling = EnglishSpelling(key, after: input.prefix)
    let candidate = spelling.preferred(for: key, guesses: guesses, capitalized: capital, fragment: fragment)
    // An explicit apostrophe is evidence for a contraction or a name.
    // Never silently delete it (for example, turning “we’ll” into “well”).
    if key.contains("'"), candidate?.contains("'") != true {
      return nil
    }
    return candidate.map(EnglishUsage.display)
  }
}
