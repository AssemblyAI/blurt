import UIKit

extension KeyboardSuggestions {
  struct Input: Equatable {
    let document: UUID
    let word: String
    let context: String
    let after: String
    let straightQuotes: Bool
    let capitalization: UITextAutocapitalizationType

    private var capitalizesNextWord: Bool {
      if capitalization == .sentences, let last = context.last(where: { $0 != " " }) {
        return last.isNewline || ".!?".contains(last)
      }
      return capitalization == .words
    }

    /// Only search the already bounded context when ranking a suggestion.
    /// Cursor validation needs only the context and word themselves.
    func recentWord(where matches: (Substring) -> Bool) -> String? {
      guard let first = word.first?.lowercased() else {
        return nil
      }
      let recent: Substring? = context.split(separator: " ").last { token in
        token.first?.lowercased() == first && token.count >= 4 && token.allSatisfy(\.isLetter)
          && matches(token)
      }
      return recent.map(String.init)
    }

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
      let initialCapital = word.first?.isUppercase ?? capitalizesNextWord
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

  /// A double letter typed on the wrong syllable preserves the sequence
  /// of letters once adjacent repetitions are collapsed.
  static func movedDuplicate(_ word: String, to guess: String) -> Bool {
    guard word.count >= 6, word.count == guess.count, word != guess else {
      return false
    }
    func collapsed(_ text: String) -> String {
      text.reduce(into: "") { result, letter in
        if result.last != letter { result.append(letter) }
      }
    }
    return collapsed(word) == collapsed(guess)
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
      return word.count >= 3 && insertsApostrophe(guess, into: word.lowercased())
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
      let previous = input.recentWord(where: { name in
        guard name.first?.isUppercase == true else {
          return false
        }
        return key == name.lowercased() || (capital && Self.isCloseCorrection(key, name.lowercased()))
      })
    {
      return previous
    }
    guard !input.context.isEmpty || key.contains("'") || (capital && key.count >= 5),
      !EnglishUsage.shared.isFragment(key, after: input.context, first: completions.first)
    else {
      return nil
    }
    let fragment = completions.first?.lowercased().hasPrefix(key) == true
    var spelling = EnglishSpelling(key, after: input.context)
    let candidate = spelling.preferred(for: key, guesses: guesses, capitalized: capital, fragment: fragment)
    // An explicit apostrophe is evidence for a contraction or a name.
    // Never silently delete it (for example, turning “we’ll” into “well”).
    if key.contains("'"), candidate?.contains("'") != true {
      return nil
    }
    return candidate.map(EnglishUsage.shared.display)
  }
}

extension KeyboardSuggestions {
  /// TextKit takes UTF-16 offsets into the entire string. Only the final
  /// word is eligible for replacement, even if an earlier word is wrong.
  struct Query {
    static let language = "en_US"
    let text: String
    let word: String
    let range: NSRange

    init(_ word: String, after context: String) {
      self.word = word.replacingOccurrences(of: "’", with: "'")
      text = context + self.word
      range = NSRange(location: context.utf16.count, length: word.utf16.count)
    }
  }

  /// For an accepted spelling we only use guesses that insert one apostrophe.
  /// Keep checking names, unfamiliar words, English contraction endings and
  /// any variant UIKit itself offers, even if the literal word is also valid.
  static func needsApostropheCheck(_ word: String, completions: [String]) -> Bool {
    guard !word.contains("'") else {
      return false
    }
    if ["s", "t", "m", "d", "ll", "ve", "re"].contains(where: word.hasSuffix)
      || EnglishUsage.shared.frequency[word] == nil
    {
      return true
    }
    return completions.contains { insertsApostrophe($0, into: word) }
  }

  static func insertsApostrophe(_ guess: String, into key: String) -> Bool {
    guess.count == key.count + 1 && guess.filter { $0 != "'" && $0 != "’" }.lowercased() == key
  }

  /// Compare the two readings at their common prefix, before the apostrophe.
  /// A valid spelling wins unless UIKit ranks the contraction ahead of it.
  static func prefersContraction(_ candidate: String, over key: String, options: [String], misspelled: Bool) -> Bool {
    let alternative = candidate.lowercased().replacingOccurrences(of: "’", with: "'")
    let ranked = options.map { $0.lowercased().replacingOccurrences(of: "’", with: "'") }
    guard let position = ranked.firstIndex(of: alternative) else {
      return misspelled && !ranked.contains(key)
    }
    guard let literal = ranked.firstIndex(of: key) else {
      return true
    }
    // Keep valid text on a near tie below the leading suggestion.
    return position == 0 || position + 1 < literal
  }

  static func systemCorrection(_ input: Input, key: String, guesses: [String], completions: [String]) -> String? {
    guard let guess = guesses.first else {
      return nil
    }
    let candidate = input.formatted(guess)
    if guesses.count == 1, completions.isEmpty, Self.movedDuplicate(key, to: guess.lowercased()) {
      return candidate
    }
    if EnglishPredictions.nearbyCorrection(key, candidate.lowercased(), completions: completions) {
      return candidate
    }
    // Skip a hyphenated rendering of the same spelling if UIKit has a
    // nearby alternative. Keep its ranked order for ordinary guesses.
    if guess.contains("-"), guess.filter(\.isLetter).lowercased() == key,
      let next = guesses.dropFirst().first, next.first?.isLowercase == true, Self.isCloseCorrection(input.word, next)
    {
      return input.formatted(next)
    }
    guard Self.isCloseCorrection(input.word, candidate) else {
      return nil
    }
    // A partial word like “tomor” can be one substitution away from
    // “tumor”. Prefer a real continuation over changing or dropping a
    // letter. Retain corrections for transpositions and missing letters.
    if candidate.count <= key.count, candidate.lowercased().sorted() != key.sorted(),
      completions.contains(where: { $0.count > key.count && $0.lowercased().hasPrefix(key) }),
      !(key.count == 4 && EnglishPredictions.adjacentSubstitution(key, candidate.lowercased()))
    {
      return nil
    }
    return candidate
  }
}

extension KeyboardSuggestions {
  func correction(for input: Input, guesses: [String], completions: [String], misspelled: Bool) -> String? {
    let key = input.word.lowercased()
    if let guess = guesses.first, guess.lowercased() == key {
      return nil
    }
    if let contraction = guesses.first, Self.insertsApostrophe(contraction, into: key) {
      guard input.after.isEmpty else {
        return nil
      }
      let stem = String(input.word.prefix(contraction.prefix(while: \.isLetter).count))
      let options = spellingOverride?(stem).completions ?? complete(Query(stem, after: input.context))
      if Self.prefersContraction(contraction, over: key, options: options, misspelled: misspelled) {
        return input.formatted(contraction)
      }
      return nil
    }
    let normalized = key.replacingOccurrences(of: "’", with: "'")
    guard misspelled || normalized.contains("'") else {
      return nil
    }
    if let guess = guesses.first, Self.removesDuplicate(key, to: guess.lowercased()) {
      return input.formatted(guess)
    }
    if input.after.isEmpty, misspelled,
      let completion = EnglishPredictions.completion(key, after: input.context, from: completions)
    {
      return input.formatted(completion)
    }
    // Preserve explicit apostrophes and protect names from unrelated substitutions.
    if guesses.first?.first?.isUppercase != true, !normalized.contains("'"),
      let candidate = Self.systemCorrection(input, key: key, guesses: guesses, completions: completions)
    {
      return candidate
    }
    guard input.after.isEmpty else {
      return nil
    }
    return contextualCorrection(input, key: normalized, guesses: guesses, completions: completions).map(input.formatted)
  }
}
