import Testing

@testable import BlurtiOSCore

@MainActor
@Suite("Correction candidates")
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

  @Test("A flagged word takes the checker's leading fix, and names and fragments are left alone")
  func candidates() {
    #expect(correction("Please cakk", guesses: ["cake", "call", "calk"]) == "cake")
    // A guess that extends the word marks an unfinished fragment.
    #expect(correction("I started writin", guesses: ["writing"]) == nil)
    // A capitalized guess marks a name.
    #expect(correction("We met on mondah", guesses: ["Monday", "monad"]) == "Monday")
    #expect(correction("I work with rivard", guesses: ["Rivard", "richard"]) == nil)
  }
}
