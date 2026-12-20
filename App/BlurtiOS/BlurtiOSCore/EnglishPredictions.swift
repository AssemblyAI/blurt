import Foundation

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
