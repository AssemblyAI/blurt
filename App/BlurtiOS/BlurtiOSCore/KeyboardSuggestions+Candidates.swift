extension KeyboardSuggestions {
  /// When no correction was proposed for a flagged word, take the checker's
  /// first close guess.
  func closeGuess(for current: Input, guesses: [String]) -> String? {
    let word = current.word
    // The checker flags a lowercase name only to capitalize it.
    guard current.after.isEmpty, guesses.first?.lowercased() != word.lowercased() else {
      return nil
    }
    // Cutting letters off the end is too weak a reading of a fragment.
    let guess = guesses.prefix(5).first { guess in
      guess.first?.isLowercase == true && guess.allSatisfy(\.isLetter) && !word.lowercased().hasPrefix(guess)
        && Self.isCloseCorrection(word, guess)
    }
    return guess.map(current.formatted)
  }
}
