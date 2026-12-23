// mutate-not-target: comparisons of the bundled model's scores, where a mutant only moves a tie.
import Foundation

extension KeyboardSuggestions {
  /// Only the bounded text snapshot and the on-device model cross actors.
  /// The document proxy and every text edit stay on the main actor.
  nonisolated struct Prediction: Sendable {
    enum Result: Sendable {
      case next([NextPiece.Candidate])
      case word(String, Reading, [String])
    }

    let model: NextPiece
    let rule: Rule
    let input: Input
    let previous: Previous?

    @concurrent
    func predict() async -> Result {
      evaluate()
    }

    func evaluate() -> Result {
      let key = input.word.lowercased().replacingOccurrences(of: "’", with: "'")
      let before = model.read(input.context)
      let found = model.suggest(after: before, typed: key, keep: 6).filter { model.real[$0.word] != nil }
      guard !key.isEmpty, !Task.isCancelled else {
        return .next(found)
      }
      let reading = Reading(of: key, after: before, among: found, by: model, rule: rule)
      guard !Task.isCancelled else {
        return .word(key, reading, [])
      }
      return .word(key, reading, revision(key, single: reading.single))
    }

    /// A Space struck one letter early or late leaves two words to mend together.
    private func revision(_ key: String, single: Float?) -> [String] {
      guard let previous, !model.known.contains(key), input.word.first?.isLowercase == true else {
        return []
      }
      let shifts = previous.shifts(with: key).filter { $0.allSatisfy(model.known.contains) }
      guard !shifts.isEmpty else {
        return []
      }
      let before = model.read(previous.typed.context)
      let kept =
        model.score(ofAll: [previous.committed.lowercased()], after: before, typed: true) + (single ?? -.infinity)
      let moved =
        shifts
        .map { (words: $0, score: model.score(ofAll: $0, after: before, typed: true)) }
        .max { $0.score < $1.score }
      guard let moved, moved.score > kept else {
        return []
      }
      return moved.words
    }
  }

  /// A real word left as typed is read again once the word after it is known,
  /// so "went form the" can become "went from the".
  nonisolated struct LookBack: Sendable {
    let model: NextPiece
    let previous: Input
    let key: String
    let word: String
    let tried: Int
    let lead: Float

    @concurrent
    func predict() async -> String? {
      evaluate()
    }

    func evaluate() -> String? {
      let before = model.read(previous.context)
      let later = word.lowercased().replacingOccurrences(of: "’", with: "'").split(separator: " ").map(String.init)
      func total(_ candidate: String) -> Float {
        let written = KeyboardSuggestions.shown(candidate, for: previous)
        return model.score(of: candidate, after: before, typed: key)
          + model.score(ofAll: later, after: model.read(previous.context + written + " "), typed: true)
      }
      let kept = total(key)
      let best = model.neighbours(of: key)
        .prefix(tried)
        .map { (word: $0, score: total($0)) }
        .max { $0.score < $1.score }
      guard let best, best.score > kept + lead else {
        return nil
      }
      return KeyboardSuggestions.shown(best.word, for: previous) + " " + word
    }
  }
}
