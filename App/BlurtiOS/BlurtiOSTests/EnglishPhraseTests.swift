import Foundation
import Testing

@testable import BlurtiOSCore

@MainActor
@Suite("Multiword autocorrection")
struct EnglishPhraseTests {
  private let proxy = FakeProxy()
  private let bar = KeyboardSuggestions.withModels()

  init() {
    bar.spellingOverride = { word in (word.lowercased() == "heary" ? ["heart"] : [], []) }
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

  @Test("Without the model a flagged word still takes its fix and a known word stays")
  func unloaded() {
    let unloaded = KeyboardSuggestions()
    unloaded.spellingOverride = { $0 == "decidedto" ? (["decided"], []) : ([], []) }
    for (text, expected) in [("They decidedto", "decided to"), ("how ate", nil)] {
      proxy.before = text
      unloaded.typed(in: proxy, terms: [])
      #expect(unloaded.correction == expected)
    }
  }

  @Test("A following word cannot rewrite a known word")
  func rightContext() {
    for (text, terms) in [("ask if needed ", []), ("out if town ", []), ("out if town ", ["town"])] {
      proxy.before = ""
      bar.reset()
      type(text, terms: terms)
      #expect(proxy.before == text)
    }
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

  @Test("A known word stays as typed even where another fits the sentence better")
  func contextual() {
    for phrase in ["how ate", "he ate", "see you fir", "a fir", "how are"] {
      proxy.before = phrase
      bar.typed(in: proxy, terms: [])
      #expect(bar.correction == nil)
    }
    #expect(EnglishPhrases.neighbor("caee", after: "take ", misspelled: true) == "care")
    #expect(EnglishPhrases.neighbor("cafe", after: "take ", misspelled: false) == nil)
  }

  @Test("Use the original letters after an earlier correction, but undo to the visible text")
  func retrospective() {
    proxy.before = "📝 "
    type("heary ou")
    #expect(proxy.before == "📝 heart ou")
    #expect(bar.original == "heart ou")
    #expect(bar.choices == ["heart ou", "hear you"])
    #expect(bar.correction == "hear you")
    type(" ")
    #expect(proxy.before == "📝 hear you ")
    proxy.backspace(with: bar)
    #expect(bar.choose("heart ou", in: proxy))
    #expect(proxy.before == "📝 heart ou")
    #expect(bar.restoration == nil)
    type(" ")
    #expect(proxy.before == "📝 heart ou ")
  }

  @Test("A following word can disambiguate a contraction, including in a straight-quote field")
  func contraction() {
    proxy.keyboardType = .asciiCapable
    type("lets go ")
    #expect(proxy.before == "let's go ")
    proxy.backspace(with: bar)
    #expect(bar.choose("lets go", in: proxy))
    #expect(proxy.before == "lets go")
    proxy.before = ""
    type("she lets go ")
    #expect(proxy.before == "she lets go ")
    #expect(EnglishPhrases.contraction("its", before: "own") == nil)
  }

  @Test("A suggestion can be kept or accepted and punctuation consumes only the supplied space")
  func tap() {
    type("Heary ou")
    #expect(bar.choose("Heart ou", in: proxy))
    #expect(proxy.before == "Heart ou ")
    type("heary ou")
    #expect(bar.choose("hear you", in: proxy))
    type("!")
    #expect(proxy.before == "Heart ou hear you!")
  }

  @Test("Earlier text is eligible only after this keyboard committed the preceding word")
  func scope() {
    proxy.before = "heary "
    type("ou")
    #expect(bar.correction == nil)
    for term in ["Heary", "OU"] {
      bar.reset()
      proxy.before = ""
      type("heary ou", terms: [term])
      #expect(bar.correction == nil)
    }
    proxy.before = ""
    type("heary ")
    proxy.after = " later"
    type("ou")
    #expect(bar.correction == nil)
  }

  @Test("A caret move, document switch or disabled field invalidates both words")
  func invalidation() {
    type("heary ou")
    proxy.documentIdentifier = UUID()
    bar.correct(before: " ", in: proxy)
    #expect(proxy.before == "heart ou")
    bar.invalidateIfMoved(in: proxy)
    #expect(bar.choices.isEmpty)
    proxy.before = ""
    type("heary ")
    proxy.before = "elsewhere "
    bar.invalidateIfMoved(in: proxy)
    proxy.before = "heart "
    type("ou")
    #expect(bar.correction == nil)
    proxy.before = ""
    type("heary ou")
    proxy.autocorrectionType = .no
    #expect(!bar.choose("hear you", in: proxy))
    #expect(proxy.before == "heart ou")
  }

  @Test("Repair a stray Space between two fragments, never between two known words")
  func singleWord() {
    type("defi nitely ")
    #expect(proxy.before == "definitely ")
    proxy.backspace(with: bar)
    #expect(bar.choose("defi nitely", in: proxy))
    #expect(proxy.before == "defi nitely")
    for pair in [("in", "to"), ("some", "time"), ("a", "part"), ("every", "day")] {
      #expect(EnglishPhrases.revise(typed: pair.0, committed: pair.0, next: pair.1) == nil)
    }
  }
}
