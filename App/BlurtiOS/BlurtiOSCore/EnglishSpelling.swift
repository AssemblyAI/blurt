/// Compare single edits of a misspelling in the same units as the bundled
/// frequency table (four points per doubling). A likely continuation and a
/// common typing error can outweigh a more frequent but unrelated word.
struct EnglishSpelling {
  private static let alphabet = "abcdefghijklmnopqrstuvwxyz'"
  private static let neighbors = Dictionary(
    uniqueKeysWithValues: alphabet.map { key in
      (key, alphabet.filter { EnglishPredictions.adjacentSubstitution(String(key), String($0)) })
    }
  )

  private let usage = EnglishUsage.shared
  private let letters: [Character]
  private let likely: [String]
  private var score = 0
  private var best: String?

  init(_ key: String, after prefix: String) {
    letters = Array(key)
    likely = EnglishUsage.shared.candidates(after: prefix)
  }

  private mutating func consider(_ candidate: String, bonus: Int) {
    guard let frequency = usage.frequency[candidate] else {
      return
    }
    let context = likely.firstIndex(of: candidate).map { max(10, 32 - $0 * 2) } ?? 0
    let points = frequency + context + bonus
    if points > score {
      score = points
      best = candidate
    }
  }

  private mutating func transpositions() {
    for index in 1..<letters.count {
      var reordered = letters
      reordered.swapAt(index - 1, index)
      consider(String(reordered), bonus: 40)
    }
  }

  /// A repeated key and an adjacent swap can occur together in a longer
  /// word. Only try both edits if no single edit was convincing.
  private mutating func repeatedKeyAndSwap() {
    guard letters.count >= 5, score < 37 else {
      return
    }
    for index in 1..<letters.count where letters[index] == letters[index - 1] {
      var reduced = letters
      reduced.remove(at: index)
      for position in 1..<reduced.count {
        reduced.swapAt(position - 1, position)
        consider(String(reduced), bonus: 4)
        reduced.swapAt(position - 1, position)
      }
    }
  }

  private mutating func replacements() {
    for index in letters.indices {
      var changed = letters
      for neighbor in Self.neighbors[letters[index]] ?? "" {
        changed[index] = neighbor
        consider(String(changed), bonus: 8)
      }
      guard letters.count > 2 || letters.first == letters.last else { continue }
      changed.remove(at: index)
      let duplicate = index > 0 && letters[index] == letters[index - 1]
      let penalty = changed.count >= 4 ? 8 : -8
      consider(String(changed), bonus: duplicate && letters.count > 3 ? 21 : penalty)
    }
  }

  /// Don't add a final letter. The regular completion rules decide whether
  /// to extend a word on Space.
  private mutating func insertions() {
    for index in letters.indices {
      var changed = letters
      changed.insert("a", at: index)
      for letter in Self.alphabet {
        changed[index] = letter
        consider(String(changed), bonus: letter == "'" ? 30 : 14)
      }
    }
  }

  private mutating func dictionary(_ guesses: [String], key: String) {
    for guess in guesses.prefix(6) {
      let word = guess.lowercased().replacingOccurrences(of: "’", with: "'")
      if EnglishPredictions.adjacentSubstitution(key, word) {
        consider(word, bonus: 12)
      }
      if word.count == key.count + 1, word.hasPrefix(key.prefix(2)), word.last == key.last, !word.hasPrefix(key) {
        consider(word, bonus: 24)
      }
    }
  }

  mutating func preferred(
    for key: String, guesses: [String], capitalized: Bool, fragment: Bool, allowSplit: Bool = true
  ) -> String? {
    guard (2...16).contains(letters.count), usage.frequency[key] == nil else {
      return nil
    }
    if key.count >= 4, !capitalized,
      let reordered = guesses.prefix(5).map({ $0.lowercased() }).first(where: { candidate in
        usage.frequency[candidate] != nil && candidate.sorted() == key.sorted()
      })
    {
      return reordered
    }
    if !fragment || letters.count > 2 { transpositions() }
    if capitalized {
      return score >= 67 ? best : nil
    }
    replacements()
    if !fragment, letters.count >= 3 || !key.contains(where: { "aeiou".contains($0) }) {
      insertions()
    }
    dictionary(guesses, key: key)
    if !fragment { repeatedKeyAndSwap() }
    if allowSplit, score < 65, !fragment, let split = usage.split(letters) {
      return split
    }
    return score >= (letters.count >= 4 ? 37 : 54) ? best : nil
  }
}
