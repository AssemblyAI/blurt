import Foundation
import Testing

@testable import BlurtiOSCore

@MainActor
@Suite("Multiword autocorrection")
struct EnglishPhraseTests {
  private let proxy = FakeProxy()
  private let bar = KeyboardSuggestions(phraseCorrections: true)

  init() {
    bar.spellingOverride = { word in (word.lowercased() == "seey" ? ["seen"] : [], []) }
  }

  private func type(_ keys: String, terms: [String] = []) {
    for key in keys {
      bar.correct(before: String(key), in: proxy)
      proxy.insertText(String(key))
      bar.typed(in: proxy, terms: terms)
    }
  }

  @Test("Two or three words can occupy one token, including a bottom-row slip")
  func split() {
    for (joined, expected) in [
      ("thankyou", "thank you"), ("mywayhome", "my way home"), ("needvto", "need to"),
      ("seeyou", "see you"), ("decidedto", "decided to"),
    ] {
      #expect(EnglishPhrases.split(joined) == expected)
    }
    for word in ["someone", "into", "today", "xyzzy", "something", "xxxxyyyyzzzzzzzzzz", "你好"] {
      #expect(EnglishPhrases.split(word) == nil)
    }
  }

  @Test("The shipping keyboard keeps its original single-token behavior")
  func baseline() {
    let baseline = KeyboardSuggestions(phraseCorrections: false)
    baseline.spellingOverride = { _ in (["decided"], []) }
    proxy.before = "They decidedto"
    baseline.typed(in: proxy, terms: [])
    #expect(baseline.correction == "decided to")
    baseline.spellingOverride = { _ in ([], []) }
    proxy.before = "how ate"
    baseline.typed(in: proxy, terms: [])
    #expect(baseline.correction == nil)
  }

  @Test("Preserve automatic sentence case and protect a saved spelling")
  func sentenceCase() {
    bar.spellingOverride = { _ in (["thank"], []) }
    type("Thankyou ")
    #expect(proxy.before == "Thank you ")
    proxy.before = "Thanks! "
    type("Thankyou ", terms: ["Thankyou"])
    #expect(proxy.before == "Thanks! Thankyou ")
  }

  @Test("Identical letters can be a slip or a valid word in different contexts")
  func contextual() {
    for (phrase, expected) in [
      ("how ate", "are"), ("he ate", nil), ("see you fir", "for"), ("a fir", nil), ("how are", nil),
    ] {
      proxy.before = phrase
      bar.typed(in: proxy, terms: [])
      #expect(bar.correction == expected)
    }
    #expect(EnglishPhrases.neighbor("caee", after: "take ", misspelled: true) == "care")
    #expect(EnglishPhrases.neighbor("cafe", after: "take ", misspelled: false) == nil)
  }

  @Test("Use the original letters after an earlier correction, but undo to the visible text")
  func retrospective() {
    proxy.before = "📝 "
    type("seey ou")
    #expect(proxy.before == "📝 seen ou")
    #expect(bar.original == "seen ou")
    #expect(bar.choices == ["seen ou", "see you"])
    #expect(bar.correction == "see you")
    type(" ")
    #expect(proxy.before == "📝 see you ")
    #expect(bar.undo(in: proxy))
    #expect(proxy.before == "📝 seen ou")
    #expect(!bar.undo(in: proxy))
    type(" ")
    #expect(proxy.before == "📝 seen ou ")
  }

  @Test("A following word can disambiguate a contraction, including in a straight-quote field")
  func contraction() {
    proxy.keyboardType = .asciiCapable
    type("lets go ")
    #expect(proxy.before == "let's go ")
    #expect(bar.undo(in: proxy))
    #expect(proxy.before == "lets go")
    proxy.before = ""
    type("she lets go ")
    #expect(proxy.before == "she lets go ")
    #expect(EnglishPhrases.contraction("its", before: "own") == nil)
  }

  @Test("A suggestion can be kept or accepted and punctuation consumes only the supplied space")
  func tap() {
    type("Seey ou")
    #expect(bar.choose("Seen ou", in: proxy))
    #expect(proxy.before == "Seen ou ")
    type("seey ou")
    #expect(bar.choose("see you", in: proxy))
    type("!")
    #expect(proxy.before == "Seen ou see you!")
  }

  @Test("Earlier text is eligible only after this keyboard committed the preceding word")
  func scope() {
    proxy.before = "seey "
    type("ou")
    #expect(bar.correction == nil)
    for term in ["Seey", "OU"] {
      bar.reset()
      proxy.before = ""
      type("seey ou", terms: [term])
      #expect(bar.correction == nil)
    }
    proxy.before = ""
    type("seey ")
    proxy.after = " later"
    type("ou")
    #expect(bar.correction == nil)
  }

  @Test("A caret move, document switch or disabled field invalidates both words")
  func invalidation() {
    type("seey ou")
    proxy.documentIdentifier = UUID()
    bar.correct(before: " ", in: proxy)
    #expect(proxy.before == "seen ou")
    bar.invalidateIfMoved(in: proxy)
    #expect(bar.choices.isEmpty)
    proxy.before = ""
    type("seey ")
    proxy.before = "elsewhere "
    bar.invalidateIfMoved(in: proxy)
    proxy.before = "seen "
    type("ou")
    #expect(bar.correction == nil)
    proxy.before = ""
    type("seey ou")
    proxy.autocorrectionType = .no
    #expect(!bar.choose("see you", in: proxy))
    #expect(proxy.before == "seen ou")
  }

  @Test("Repair a stray Space between two fragments, never between two known words")
  func singleWord() {
    type("defi nitely ")
    #expect(proxy.before == "definitely ")
    #expect(bar.undo(in: proxy))
    #expect(proxy.before == "defi nitely")
    for pair in [("in", "to"), ("some", "time"), ("a", "part"), ("every", "day")] {
      #expect(EnglishPhrases.revise(typed: pair.0, committed: pair.0, next: pair.1) == nil)
    }
  }
}
