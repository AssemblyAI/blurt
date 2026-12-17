import Testing
import UIKit

@testable import BlurtiOSCore

@MainActor
@Suite("Keyboard spelling")
struct KeyboardSuggestionsTests {
  private let proxy = FakeProxy()
  private let bar = KeyboardSuggestions()

  init() {
    proxy.before = "Type teh"
    bar.spellingOverride = { _ in (["the"], ["technical"]) }
  }

  @Test("Space accepts a close correction and Backspace restores exactly the original word")
  func automatic() {
    bar.typed(in: proxy, terms: [])
    #expect(bar.choices == ["teh", "the"])
    bar.correct(before: " ", in: proxy)
    proxy.insertText(" ")
    bar.typed(in: proxy, terms: [])
    #expect(proxy.before == "Type the ")
    #expect(bar.undo(in: proxy))
    #expect(proxy.before == "Type teh")
    #expect(!bar.undo(in: proxy))
  }

  @Test("A punctuation key accepts a correction and one backspace restores the original")
  func punctuation() {
    for mark in [".", ",", "!", "?", ":", ";"] {
      bar.typed(in: proxy, terms: [])
      bar.correct(before: mark, in: proxy)
      proxy.insertText(mark)
      bar.typed(in: proxy, terms: [])
      #expect(proxy.before == "Type the" + mark)
      #expect(bar.undo(in: proxy))
      #expect(proxy.before == "Type teh")
    }
    bar.typed(in: proxy, terms: [])
    bar.correct(before: "a", in: proxy)
    #expect(proxy.before == "Type teh")
  }

  @Test("An apostrophe must come from a spelling suggestion, never a completion")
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

  @Test("The quoted word wins, and a known key term never autocorrects")
  func original() {
    bar.typed(in: proxy, terms: [])
    bar.choose("teh", in: proxy)
    #expect(proxy.before == "Type teh ")
    proxy.before = "Teh"
    bar.typed(in: proxy, terms: ["TEH"])
    #expect(bar.correction == nil)
    #expect(bar.choices == ["Technical"])
    bar.correct(before: " ", in: proxy)
    #expect(proxy.before == "Teh")
  }

  @Test("Explicit completions preserve case, punctuation and the text before the word")
  func completion() {
    proxy.before = "📝 Hel"
    proxy.after = "!"
    bar.spellingOverride = { _ in ([], ["hello", "hello", "help", "held"]) }
    bar.typed(in: proxy, terms: [])
    #expect(bar.choices == ["Hello", "Help"])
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
    #expect(bar.choices == ["Figma", "figment"])
    #expect(bar.correction == nil)
    bar.choose("Figma", in: proxy)
    #expect(proxy.before == "Use Figma ")
  }

  @Test("A literal completion precedes a weak spelling match and a repeated choice only appears once")
  func ranking() {
    proxy.before = "hel"
    bar.spellingOverride = { _ in (["hey", "her"], ["hello", "help"]) }
    bar.typed(in: proxy, terms: [])
    #expect(bar.choices == ["hello", "hey"])
    bar.reset()
    bar.typed(in: proxy, terms: ["Hello"])
    #expect(bar.choices == ["Hello", "hey"])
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
}
