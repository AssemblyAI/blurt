/// Score small edits to the last two typed tokens with the same SODA word
/// frequencies and continuation ranks used by the prediction bar. Never
/// enumerate the vocabulary or ask the system checker for another pass.
enum EnglishPhrases {
  // Keep the candidate in the simulator until the paired latency gate passes.
  #if DEBUG && targetEnvironment(simulator)
    static let enabledByDefault = true
  #else
    static let enabledByDefault = false
  #endif

  private static let usage = EnglishUsage.shared

  /// One boundary is much more likely than two. Two need evidence for
  /// both transitions. A bottom-row key can stand in for a missing Space.
  static func split(_ word: String) -> String? {
    guard (5...16).contains(word.utf8.count), usage.frequency[word] == nil,
      word.allSatisfy({ $0.isASCII && $0.isLetter })
    else {
      return nil
    }
    let letters = Array(word)
    var best: (text: String, score: Int)?
    for index in 1..<(letters.count - 1) {
      let left = String(letters[..<index])
      guard let first = usage.frequency[left], index > 1 || first >= 60 else { continue }
      let tail = letters[index...]
      func offer(_ right: String, penalty: Int) {
        guard let second = usage.frequency[right], right.count >= 2 else {
          return
        }
        let rank = usage.rank(right, after: left)
        let frequency = first + second
        guard
          rank != nil || (letters.count >= 7 && frequency >= 88 && min(first, second) >= 26)
            || (index >= 5 && right.count >= 5)
        else {
          return
        }
        let score = frequency + (rank.map { max(8, 32 - $0 * 2) } ?? 0) - penalty
        if score > best?.score ?? 0 { best = (left + " " + right, score) }
      }
      offer(String(tail), penalty: 0)
      if index >= 2, letters.count >= 7, "vb".contains(letters[index]) {
        offer(String(tail.dropFirst()), penalty: 12)
      }
      guard tail.count >= 4, letters.count >= 7 else { continue }
      for cut in (index + 2)..<letters.count - 1 {
        let middle = String(letters[index..<cut])
        guard let second = usage.frequency[middle], let pair = usage.rank(middle, after: left) else { continue }
        let last = String(letters[cut...])
        guard let third = usage.frequency[last],
          let next = usage.rank(last, after: middle, precededBy: left) ?? usage.rank(last, after: middle)
        else { continue }
        let score = first + second + third - 48 - pair - next
        if score > best?.score ?? 0 { best = (left + " " + middle + " " + last, score) }
      }
    }
    return best?.text
  }

  /// For a dictionary word require an unlikely literal, an adjacent
  /// interior key, and a very common continuation. Never displace a
  /// continuation actually seen in the training data.
  static func neighbor(_ word: String, after context: String, misspelled: Bool) -> String? {
    guard !context.isEmpty, (3...10).contains(word.utf8.count) else {
      return nil
    }
    let frequency = usage.frequency[word, default: 0]
    let repeated = frequency == 0 && word.last == word.dropLast().last
    guard frequency < 38, misspelled || word.utf8.count == 3 || repeated else {
      return nil
    }
    let options = usage.candidates(after: context)
    guard !options.contains(word) else {
      return nil
    }
    for (index, candidate) in options.prefix(16).enumerated()
    where candidate.first == word.first && EnglishPredictions.adjacentSubstitution(word, candidate) {
      if index < 4, misspelled || repeated {
        return candidate
      }
      let weight = usage.frequency[candidate, default: 0]
      if candidate.last == word.last, weight >= max(60, frequency + 24),
        index == 0 || (frequency == 0 && weight >= 66 && context.dropLast().contains(" "))
      {
        return candidate
      }
    }
    return nil
  }
}

extension EnglishPhrases {
  /// Sentence-initial “lets” and “let’s” can both be valid. Wait for
  /// evidence from the next word before changing an accepted spelling.
  static func contraction(_ word: String, before next: String) -> String? {
    guard (3...6).contains(word.utf8.count), let literal = usage.frequency[word],
      usage.rank(next, after: word) == nil
    else {
      return nil
    }
    for index in word.indices.dropFirst() {
      let variant = word[..<index] + "'" + word[index...]
      let key = String(variant)
      guard usage.frequency[key, default: 0] >= literal + 12, let rank = usage.rank(next, after: key),
        rank < 4
      else { continue }
      return usage.display(key) + " " + next
    }
    return nil
  }

  /// The previous spelling may itself have been corrected on Space.
  /// Reconstruct the keystrokes, but only revise what the user can see
  /// when there is evidence for a better boundary in the same letters.
  static func revise(typed: String, committed: String, next: String) -> String? {
    guard typed.count + next.count <= 16, typed.count + next.count >= 5,
      usage.frequency[typed] == nil || usage.frequency[next] == nil,
      usage.rank(next, after: committed) == nil
    else {
      return nil
    }
    let joined = typed + next
    if typed.count >= 2, next.count >= 2, usage.frequency[typed] == nil,
      usage.frequency[next] == nil, usage.frequency[joined, default: 0] >= 32
    {
      return joined
    }
    // An early or late space moves one letter across the boundary.
    // Demand an observed pair, not just two independent common words.
    var result: String?
    var best = 0
    for cut in [typed.count - 1, typed.count + 1] where cut >= 2 && joined.count - cut >= 2 {
      let left = String(joined.prefix(cut))
      let right = String(joined.dropFirst(cut))
      guard let rank = usage.rank(right, after: left), rank < 10,
        let first = usage.frequency[left], let second = usage.frequency[right]
      else { continue }
      let score = first + second - 2 * rank
      if score >= 90, score > best {
        result = left + " " + right
        best = score
      }
    }
    return result
  }
}
