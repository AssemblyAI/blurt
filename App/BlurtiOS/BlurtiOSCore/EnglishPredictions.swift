/// English typing rules over UIKit's ranked spelling guesses and continuations.
enum EnglishPredictions {
  /// Only consider a misspelled fragment at the end of a field. A single continuation
  /// or several forms of the same leading word are stronger than a list of alternatives.
  static func completion(_ word: String, after prefix: String, from choices: [String]) -> String? {
    let hasContext = prefix.contains(where: \.isLetter)
    guard word.count >= (hasContext ? 4 : 6), let first = choices.first,
      first.lowercased().hasPrefix(word), first.allSatisfy(\.isLetter),
      (2...5).contains(first.count - word.count)
    else {
      return nil
    }
    // Only extend an ambiguous fragment when UIKit corroborates the
    // leading word with an inflection or possessive of that same stem.
    guard choices.count > 1 else {
      return first
    }
    let alternatives = choices.dropFirst().prefix(3)
    if alternatives.contains(where: { $0.hasPrefix(first + "'") || $0.hasPrefix(first + "’") }) {
      return first
    }
    guard let second = alternatives.first, second.hasPrefix(first) else {
      return nil
    }
    let suffix = second.dropFirst(first.count)
    if suffix.count == 1 || choices.count == 2 {
      return first
    }
    return alternatives.prefix(2).contains(first + "ing") || suffix == "ly" ? first : nil
  }

  /// With room for only two continuations, use the last slot for a different
  /// stem or part of speech before showing a second form of the same word.
  static func diverseCompletions(_ choices: [String]) -> [String] {
    guard choices.count >= 3, choices[0].count >= 4, choices[1].hasPrefix(choices[0]) else {
      return choices
    }
    guard !choices[2].hasPrefix(choices[0]), !choices[2].contains(where: \.isWhitespace) else {
      return choices
    }
    var result = choices
    result.swapAt(1, 2)
    return result
  }

  static func nearbyCorrection(_ word: String, _ guess: String, completions: [String]) -> Bool {
    guard (2...3).contains(word.count), word.count == guess.count,
      word.count == 3 || word.contains(where: { "aeiou".contains($0) }),
      !completions.prefix(3).contains(where: { $0.count == word.count + 1 && $0.lowercased().hasPrefix(word) })
    else {
      return false
    }
    if let first = completions.first, first.lowercased().hasPrefix(word),
      first.count == word.count + 2, completions.dropFirst().first?.hasPrefix(first) == true
    {
      return false
    }
    return adjacentSubstitution(word, guess)
  }

  static func adjacentSubstitution(_ word: String, _ guess: String) -> Bool {
    guard word.count == guess.count else {
      return false
    }
    let differences = zip(word, guess).filter(!=)
    guard differences.count == 1, let (from, to) = differences.first,
      let start = keyPosition(from), let end = keyPosition(to)
    else {
      return false
    }
    return abs(start.row - end.row) <= 1 && abs(start.column - end.column) <= 1
  }

  private static func keyPosition(_ letter: Character) -> (row: Int, column: Double)? {
    let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
    for (row, keys) in rows.enumerated() {
      if let index = keys.firstIndex(of: letter) {
        let inset = [0.0, 0.5, 1.5][row]
        return (row, Double(keys.distance(from: keys.startIndex, to: index)) + inset)
      }
    }
    return nil
  }
}

extension NextWordCPU.Prediction {
  private static func swap(_ word: String, _ candidate: String) -> Bool {
    let prefix = zip(word, candidate).prefix(while: ==).count
    let left = word.dropFirst(prefix)
    let right = candidate.dropFirst(prefix)
    return left.count >= 2 && left.prefix(2).reversed().elementsEqual(right.prefix(2))
      && left.dropFirst(2) == right.dropFirst(2)
  }

  private static func slip(_ word: String, _ candidate: String) -> Bool {
    guard candidate != word, candidate.allSatisfy(\.isLowercase) else {
      return false
    }
    if word.count == candidate.count {
      return swap(word, candidate) || (word.count >= 3 && EnglishPredictions.adjacentSubstitution(word, candidate))
    }
    guard word.count >= 4, word.count == candidate.count + 1 else {
      return false
    }
    let prefix = zip(word, candidate).prefix(while: ==).count
    let tail = word.dropFirst(prefix)
    return word.prefix(prefix).last == tail.first && tail.dropFirst() == candidate.dropFirst(prefix)
  }

  /// Don't ask UIKit for extra guesses on every accepted word.
  func hasNeighbor(of word: String) -> Bool {
    word.count >= 3 && words.contains { Self.slip(word, $0) }
  }

  /// Offer only plausible edits. Space accepts one only for a word the checker flags.
  func alternative(to word: String, guess: String) -> String? {
    guard (3...12).contains(word.count), word.allSatisfy(\.isLowercase),
      let value = score(guess), value >= -3, Self.slip(word, guess),
      value - (score(word) ?? -.infinity) >= 3
    else {
      return nil
    }
    return guess
  }

  /// Retain the strongest adjacent-key reading until the following word.
  /// Require agreement on the left before using the right as evidence.
  func deferredAlternative(_ word: String) -> String? {
    guard (2...10).contains(word.count), word.allSatisfy(\.isLowercase),
      let candidate = words.first, let literal = score(word), literal <= -3,
      EnglishPredictions.adjacentSubstitution(word, candidate)
    else {
      return nil
    }
    return candidate
  }

  /// Rerank plausible edits only. The spelling checker supplies candidates,
  /// including missing letters that need more than a simple prefix completion.
  func preferred(_ word: String, guesses: [String], replacing current: String?) -> String? {
    guard (2...12).contains(word.count), word.allSatisfy(\.isLowercase), !guesses.isEmpty else {
      return nil
    }
    if let current, !current.allSatisfy(\.isLowercase) {
      return nil
    }
    if current == nil, let split = joinedWords(word, guesses: guesses) {
      return split
    }
    let ranked = guesses.prefix(8).compactMap { candidate -> (word: String, score: Float)? in
      guard let value = score(candidate),
        Self.slip(word, candidate)
          || (candidate.count == word.count + 1 && KeyboardSuggestions.isCloseCorrection(word, candidate))
      else {
        return nil
      }
      return (candidate, value)
    }
    // Scores are relative to the most likely next word (zero). Require
    // stronger support to override UIKit's ordering, especially on two keys.
    guard let best = ranked.max(by: { $0.score < $1.score }), best.word != current,
      best.score >= (best.word == guesses.first ? -7 : -4),
      best.score >= (score(word) ?? -.infinity) + 3
    else {
      return nil
    }
    if word.count == 2, best.word != guesses.first || best.score != 0 {
      return nil
    }
    if let current, !improves(current, for: word, score: best.score) {
      return nil
    }
    if let first = ranked.first, first.word != best.word, best.score < first.score + 1.5 {
      return nil
    }
    return best.word
  }

  /// Demand a tenfold advantage over the existing fix. Only a strong
  /// candidate can displace a literal completion outside the vocabulary.
  private func improves(_ current: String, for word: String, score value: Float) -> Bool {
    if let original = score(current) {
      return value >= original + 2.3
    }
    return current.hasPrefix(word) && value >= -3.7
  }

  private func joinedWords(_ word: String, guesses: [String]) -> String? {
    guesses.prefix(4).first { guess in
      guard guess.count == word.count + 1, guess.contains(" "), guess.filter({ $0 != " " }) == word else {
        return false
      }
      let parts = guess.components(separatedBy: " ")
      return parts.count == 2 && parts.allSatisfy { $0.count >= 2 && score($0) != nil } && words.contains(parts[0])
    }
  }
}
