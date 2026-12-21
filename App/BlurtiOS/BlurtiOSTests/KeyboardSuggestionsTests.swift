import Testing
import UIKit

@testable import BlurtiOSCore

@MainActor
@Suite("Keyboard spelling")
struct KeyboardSuggestionsTests {
  private let proxy = FakeProxy()
  private let bar = KeyboardSuggestions.withModels()

  init() {
    proxy.before = "Type teh"
    bar.spellingOverride = { _ in (["the"], ["technical"]) }
  }

  @Test(
    "Backspace removes only the separator and offers the original for a tap",
    arguments: [" ", ".", ",", "!", "?", ":", ";"])
  func automatic(separator: String) {
    bar.typed(in: proxy, terms: [])
    #expect(bar.choices == ["teh", "the", "technical"])
    bar.correct(before: separator, in: proxy)
    proxy.insertText(separator)
    bar.typed(in: proxy, terms: [])
    #expect(proxy.before == "Type the" + separator)
    proxy.backspace(with: bar)
    #expect(proxy.before == "Type the")
    #expect(bar.choices.first == "teh")
    #expect(bar.choose("teh", in: proxy))
    #expect(proxy.before == "Type teh")
    #expect(bar.restoration == nil)
  }

  @Test("A letter does not commit a pending correction")
  func keepTyping() {
    bar.typed(in: proxy, terms: [])
    bar.correct(before: "a", in: proxy)
    #expect(proxy.before == "Type teh")
  }

  @Test("UIKit spelling guesses can supply apostrophes, completions alone cannot")
  func contraction() {
    proxy.before = "Dont"
    bar.spellingOverride = { _ in (["don’t"], []) }
    bar.typed(in: proxy, terms: [])
    #expect(bar.correction == "Don’t")
    bar.correct(before: " ", in: proxy)
    #expect(proxy.before == "Don’t")
    proxy.before = "well"
    bar.spellingOverride = { _ in ([], ["we’ll"]) }
    bar.typed(in: proxy, terms: [])
    #expect(bar.correction == nil)
  }

  @Test("Space and punctuation accept an apostrophe supplied by the spelling service")
  func missingApostrophe() {
    for (typed, expected, separator) in [
      ("im", "I’m", " "), ("Im", "I’m", ","), ("cant", "can’t", " "), ("Cant", "Can’t", "!"),
      ("ive", "I’ve", " "), ("wont", "won’t", "."), ("thats", "that’s", " "), ("Whats", "What’s", "?"),
    ] {
      bar.spellingOverride = { _ in ([expected], []) }
      proxy.before = "Today " + typed
      bar.typed(in: proxy, terms: [])
      #expect(bar.choices == [typed, expected])
      bar.correct(before: separator, in: proxy)
      proxy.insertText(separator)
      bar.typed(in: proxy, terms: [])
      #expect(proxy.before == "Today " + expected + separator)
      proxy.backspace(with: bar)
      #expect(bar.choose(typed, in: proxy))
      #expect(proxy.before == "Today " + typed)
    }
  }

  @Test("An opening contraction can be a literal word in context")
  func openingContractions() {
    for (prefix, typed, expected) in [
      ("We ", "were", "we’re"), ("I feel ", "ill", "I’ll"), ("It lost ", "its", "it’s"),
    ] {
      bar.spellingOverride = { _ in ([expected], [expected, typed]) }
      proxy.before = typed
      bar.typed(in: proxy, terms: [])
      #expect(bar.correction == expected)
      bar.spellingOverride = { _ in ([expected], [typed, expected]) }
      proxy.before = prefix + typed
      bar.typed(in: proxy, terms: [])
      #expect(bar.correction == nil)
      proxy.before = typed
      proxy.after = " here"
      bar.typed(in: proxy, terms: [])
      #expect(bar.correction == nil)
      proxy.after = ""
    }
  }

  @Test("Respect the field, saved words, and an explicit choice to keep the original")
  func contractionPreferences() {
    proxy.before = "cant"
    bar.spellingOverride = { _ in (["can't"], ["cantaloupe"]) }
    bar.typed(in: proxy, terms: [])
    #expect(bar.choices == ["cant", "can’t", "cantaloupe"])
    bar.choose("cant", in: proxy)
    #expect(proxy.before == "cant ")
    proxy.before = "im"
    bar.spellingOverride = { _ in (["I'm"], []) }
    bar.typed(in: proxy, terms: ["IM"])
    #expect(bar.correction == nil)
    bar.reset()
    proxy.keyboardType = .asciiCapable
    bar.typed(in: proxy, terms: [])
    #expect(bar.correction == "I'm")
    proxy.before = "We were"
    bar.spellingOverride = { _ in ([], ["we’re"]) }
    bar.typed(in: proxy, terms: [])
    #expect(bar.correction == nil)
  }

  @Test("The quoted word wins, and a known key term never autocorrects")
  func original() {
    bar.typed(in: proxy, terms: [])
    bar.choose("teh", in: proxy)
    #expect(proxy.before == "Type teh ")
    proxy.before = "Teh"
    bar.typed(in: proxy, terms: ["TEH"])
    #expect(bar.correction == nil)
    #expect(bar.choices == ["Teh", "Technical"])
    bar.correct(before: " ", in: proxy)
    #expect(proxy.before == "Teh")
  }

  @Test("Explicit completions preserve case, punctuation and the text before the word")
  func completion() {
    proxy.before = "📝 Hel"
    proxy.after = "!"
    bar.spellingOverride = { _ in ([], ["hello", "hello", "help", "held"]) }
    bar.typed(in: proxy, terms: [])
    #expect(bar.choices == ["Hel", "Hello", "Help"])
    #expect(bar.correction == nil)
    bar.choose("Hello", in: proxy)
    #expect(proxy.before == "📝 Hello")
    #expect(proxy.after == "!")
  }

  @Test("Saved words keep their casing and prevent a competing automatic correction")
  func savedName() {
    proxy.before = "Use figm"
    bar.spellingOverride = { _ in (["film"], ["figment"]) }
    bar.typed(in: proxy, terms: ["Figma Studio", "Figma"])
    #expect(bar.choices == ["figm", "Figma", "figment"])
    #expect(bar.correction == nil)
    bar.choose("Figma", in: proxy)
    #expect(proxy.before == "Use Figma ")
  }

  @Test("Both literal completions precede weak spelling matches and deduplicate saved names")
  func ranking() {
    proxy.before = "hel"
    bar.spellingOverride = { _ in (["hey", "her"], ["hello", "help"]) }
    bar.typed(in: proxy, terms: [])
    #expect(bar.choices == ["hel", "hello", "help"])
    bar.reset()
    bar.typed(in: proxy, terms: ["Hello"])
    #expect(bar.choices == ["hel", "Hello", "help"])
  }

  @Test("Tapping the third choice supplies a space that yields to punctuation")
  func completionSpacing() {
    #expect(!bar.isTyping)
    bar.typed(in: proxy, terms: [])
    bar.choose("technical", in: proxy)
    #expect(proxy.before == "Type technical ")
    #expect(bar.restoration == nil)
    bar.invalidateIfMoved(in: proxy)
    bar.correct(before: ",", in: proxy)
    proxy.insertText(",")
    #expect(proxy.before == "Type technical,")
    #expect(bar.choices.isEmpty)
    #expect(bar.isTyping)
  }

  @Test("Punctuation leaves a typed space intact and cannot edit another field")
  func protectedSpaces() {
    bar.typed(in: proxy, terms: [])
    bar.correct(before: " ", in: proxy)
    proxy.insertText(" ")
    bar.typed(in: proxy, terms: [])
    bar.correct(before: ".", in: proxy)
    #expect(proxy.before == "Type the ")
    #expect(bar.isTyping)
    proxy.before = "Type teh"
    bar.typed(in: proxy, terms: [])
    bar.choose("the", in: proxy)
    proxy.documentIdentifier = UUID()
    bar.correct(before: "!", in: proxy)
    #expect(proxy.before == "Type the ")
    bar.invalidateIfMoved(in: proxy)
    #expect(!bar.isTyping)
  }

  @Test("Typing stays compact between words until the field empties or dictation takes over")
  func typingMode() {
    for text in ["a", "ab", "ab ", "ab c"] {
      proxy.before = text
      bar.typed(in: proxy, terms: [])
      #expect(bar.isTyping)
    }
    proxy.before = ""
    bar.typed(in: proxy, terms: [])
    #expect(!bar.isTyping)
    proxy.before = "ab"
    bar.typed(in: proxy, terms: [])
    bar.reset()
    #expect(!bar.isTyping)
    #expect(bar.choices.isEmpty)
  }

  @Test("A moved cursor, selection, or different field invalidates a pending edit")
  func stale() {
    bar.typed(in: proxy, terms: [])
    proxy.documentIdentifier = UUID()
    bar.choose("the", in: proxy)
    #expect(proxy.before == "Type teh")
    bar.typed(in: proxy, terms: [])
    proxy.before = "Other teh"
    bar.correct(before: " ", in: proxy)
    #expect(proxy.before == "Other teh")
    proxy.selected = "text"
    bar.invalidateIfMoved(in: proxy)
    #expect(bar.choices.isEmpty)
  }

  @Test("Skip credentials, field opt-outs, URLs, and the middle of a word")
  func privacy() {
    bar.spellingOverride = { _ in
      Issue.record("This field should not reach the spelling service")
      return ([], [])
    }
    proxy.isSecureTextEntry = true
    bar.typed(in: proxy, terms: [])
    proxy.isSecureTextEntry = false
    proxy.textContentType = .oneTimeCode
    bar.typed(in: proxy, terms: [])
    proxy.textContentType = nil
    proxy.autocorrectionType = .no
    bar.typed(in: proxy, terms: [])
    proxy.autocorrectionType = .default
    proxy.keyboardType = .URL
    bar.typed(in: proxy, terms: [])
    proxy.keyboardType = .default
    proxy.after = "more"
    bar.typed(in: proxy, terms: [])
    #expect(bar.choices.isEmpty)
  }
}

extension KeyboardSuggestionsTests {
  @Test("Another delete or a change of field withdraws the restoration")
  func restorationScope() {
    for move in [false, true] {
      proxy.before = "Type teh"
      bar.typed(in: proxy, terms: [])
      bar.correct(before: " ", in: proxy)
      proxy.insertText(" ")
      proxy.backspace(with: bar)
      #expect(bar.restoration == "teh")
      if move {
        proxy.documentIdentifier = UUID()
        #expect(!bar.choose("teh", in: proxy))
        #expect(proxy.before == "Type the")
      } else {
        proxy.backspace(with: bar)
        #expect(proxy.before == "Type th")
        #expect(bar.correction == nil)
        bar.correct(before: " ", in: proxy)
        #expect(proxy.before == "Type th")
      }
      #expect(bar.restoration == nil)
    }
  }

  @Test("Automatic changes are limited to nearby spellings")
  func distance() {
    #expect(KeyboardSuggestions.isCloseCorrection("teh", "the"))
    #expect(KeyboardSuggestions.isCloseCorrection("helllo", "hello"))
    #expect(KeyboardSuggestions.isCloseCorrection("helo", "hello"))
    #expect(KeyboardSuggestions.isCloseCorrection("hellp", "hello"))
    #expect(!KeyboardSuggestions.isCloseCorrection("hel", "hell"))
    #expect(!KeyboardSuggestions.isCloseCorrection("cat", "car"))
    #expect(!KeyboardSuggestions.isCloseCorrection("foo", "football"))
    #expect(!KeyboardSuggestions.isCloseCorrection("ime", "time"))
  }

  @Test("Prefer a name’s possessive over dropping the final s, even after automatic capitalization")
  func namePossessive() {
    // UIKit accepts “Florences” but flags the lowercase spelling.
    bar.spellingOverride = { word in word == "florences" ? (["Florence", "Florence's"], []) : ([], []) }
    for word in ["florences", "Florences"] {
      proxy.before = word
      bar.typed(in: proxy, terms: [])
      #expect(bar.choices == [word, "Florence’s"])
      bar.correct(before: " ", in: proxy)
      proxy.insertText(" ")
      bar.typed(in: proxy, terms: [])
      #expect(proxy.before == "Florence’s ")
      proxy.backspace(with: bar)
      #expect(bar.choose(word, in: proxy))
      #expect(proxy.before == word)
    }
  }

  @Test("A possessive respects straight quotes, saved terms and tapping the original")
  func possessivePreferences() {
    proxy.keyboardType = .asciiCapable
    proxy.before = "Meet olivias"
    bar.spellingOverride = { _ in (["Olivia’s"], []) }
    bar.typed(in: proxy, terms: ["Olivias"])
    #expect(bar.correction == nil)
    bar.reset()
    bar.typed(in: proxy, terms: [])
    #expect(bar.correction == "Olivia's")
    #expect(bar.choose("olivias", in: proxy))
    #expect(proxy.before == "Meet olivias ")
  }

  @Test("Leave plurals, names ending in s and unrelated possessive guesses alone")
  func literalEndings() {
    for (word, guesses) in [
      ("Dogs", []), ("flowers", ["blowers", "flower's"]), ("Frances", ["Frances", "France's"]),
      ("carlos", ["Carlos", "Carlo’s"]), ("sundays", ["Sundays", "Sunday's"]), ("alexs", ["Alexis’s"]),
    ] {
      proxy.before = word
      bar.spellingOverride = { _ in (guesses, []) }
      bar.typed(in: proxy, terms: [])
      #expect(bar.correction == nil, "\(word) should stay as typed")
    }
  }
}
