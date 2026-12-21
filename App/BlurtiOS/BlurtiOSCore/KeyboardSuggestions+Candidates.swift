import Foundation

extension KeyboardSuggestions {
  /// The leading guess can be a real word that does not fit the sentence, and
  /// the checker ranks by spelling alone. Score its other close guesses, then
  /// more distant guesses and words the model expects here under a stricter
  /// threshold. Accept the best one the verifier supports.
  func verifiedGuess(
    for current: Input, guesses: [String], rejected: String?, prediction: NextWordCPU.Prediction?
  ) -> String? {
    let word = current.word
    // The checker flags a lowercase name only to capitalize it.
    guard let predictor, current.after.isEmpty, guesses.first?.lowercased() != word.lowercased() else {
      return nil
    }
    // Cutting letters off the end is too weak a reading of a fragment.
    let plain = guesses.prefix(5).filter { guess in
      guess.first?.isLowercase == true && guess.allSatisfy(\.isLetter) && !word.lowercased().hasPrefix(guess)
    }
    let close = plain.filter { Self.isCloseCorrection(word, $0) }
    var distant: [String] = []
    // A capitalized guess marks a name typed in lowercase, and a guess that
    // only extends the word marks an unfinished fragment. Leave both alone.
    if word.count >= 4, word.allSatisfy(\.isLowercase),
      !guesses.prefix(3).contains(where: { $0.first?.isUppercase == true || $0.hasPrefix(word) })
    {
      distant = plain.prefix(3).filter { EnglishPredictions.distance(word, $0, limit: 2) <= 2 }
      distant += prediction?.likely(near: word) ?? []
      distant.removeAll(where: close.contains)
    }
    var best: (guess: String, score: Float)?
    for (index, guess) in (close + distant).enumerated() where guess.lowercased() != rejected?.lowercased() {
      let score = predictor.editScore(
        after: current.context, typed: word, proposed: guess, following: "", prediction: prediction
      )
      let threshold = index < close.count ? EditVerifier.boundaryThreshold : EditVerifier.distantThreshold
      if score >= threshold, score > best?.score ?? -.infinity {
        best = (guess, score)
      }
    }
    return best.map { current.formatted($0.guess) }
  }
}

extension NextWordCPU.Prediction {
  /// Vocabulary words that fit the sentence, share the first letter and sit
  /// within one edit of a short word or two edits of a longer one.
  func likely(near word: String) -> [String] {
    let limit = word.count >= 6 ? 2 : 1
    return
      ids
      .filter { entry in
        entry.value != 0 && scores[entry.value] - peak >= -8 && abs(entry.key.count - word.count) <= limit
          && entry.key.first == word.first && !entry.key.hasPrefix(word)
          && EnglishPredictions.distance(word, entry.key, limit: limit) <= limit
      }
      .sorted { scores[$0.value] > scores[$1.value] }
      .prefix(4)
      .map(\.key)
  }
}

extension EnglishPredictions {
  /// Insertions, deletions, substitutions and adjacent swaps between two
  /// words. Anything beyond the limit reports the limit plus one.
  static func distance(_ first: String, _ second: String, limit: Int) -> Int {
    let source = Array(first)
    let target = Array(second)
    guard abs(source.count - target.count) <= limit else {
      return limit + 1
    }
    var earlier: [Int] = []
    var previous = Array(0...target.count)
    for row in source.indices {
      var current = [row + 1]
      for column in target.indices {
        var cost = min(previous[column + 1], current[column]) + 1
        cost = min(cost, previous[column] + (source[row] == target[column] ? 0 : 1))
        if row > 0, column > 0, source[row] == target[column - 1], source[row - 1] == target[column] {
          cost = min(cost, earlier[column - 1] + 1)
        }
        current.append(cost)
      }
      earlier = previous
      previous = current
    }
    return min(previous[target.count], limit + 1)
  }
}
