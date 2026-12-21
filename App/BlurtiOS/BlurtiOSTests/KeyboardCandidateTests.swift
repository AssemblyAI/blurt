import Foundation
import Testing

@testable import BlurtiOSCore

@MainActor
@Suite("Verified correction candidates")
struct KeyboardCandidateTests {
  private let proxy = FakeProxy()
  private let bar = KeyboardSuggestions.withModels()

  private func correction(_ text: String, guesses: [String]) -> String? {
    bar.reset()
    bar.spellingOverride = { _ in (guesses, []) }
    proxy.before = text
    bar.typed(in: proxy, terms: [])
    return bar.correction
  }

  @Test("Edit distance counts swaps once and stops at the limit")
  func distance() {
    #expect(EnglishPredictions.distance("weekend", "weekend", limit: 2) == 0)
    #expect(EnglishPredictions.distance("teh", "the", limit: 1) == 1)
    #expect(EnglishPredictions.distance("weekwne", "weekend", limit: 2) == 2)
    #expect(EnglishPredictions.distance("weekwne", "weekday", limit: 2) == 3)
    #expect(EnglishPredictions.distance("cat", "category", limit: 2) == 3)
  }

  @Test("Expected words must share the first letter and stay within the edit budget")
  func likely() {
    let scores = NextWordCPU.Prediction(
      words: ["weekend"],
      ids: ["weekend": 1, "weekday": 2, "weakened": 3, "keen": 4, "weeken": 5, "leekend": 6],
      scores: [0, 9, 9, 1, 9, 8, 9],
      peak: 10
    )
    #expect(scores.likely(near: "weekwne") == ["weekend", "weeken"])
    #expect(scores.likely(near: "weekn") == ["weeken"])
    #expect(scores.likely(near: "weeke").isEmpty)
  }

  @Test("The verifier picks among later guesses and expected words, and leaves names alone")
  func candidates() {
    // The checker's first guess does not fit. The second does.
    #expect(correction("Please cakk", guesses: ["cake", "call", "calk"]) == "call")
    // The checker offers nothing close. The sentence does.
    #expect(correction("See you this weekwne", guesses: ["weekly"]) == "weekend")
    // A guess that extends the word marks an unfinished fragment.
    #expect(correction("I started writin", guesses: ["writing"]) == nil)
    #expect(correction("That was the whole purpiae", guesses: ["purple"]) == "purpose")
    // A capitalized guess marks a name.
    #expect(correction("We met on mondah", guesses: ["Monday", "monad"]) == "Monday")
    #expect(correction("I work with rivard", guesses: ["Rivard", "richard"]) == nil)
  }
}
