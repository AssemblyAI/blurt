import BlurtiOSCore
import Testing
import UIKit

@Suite("Keyboard auto-capitalization")
struct KeyboardAutoCaseTests {
  @Test(
    "Indenting a new line retains capitalization",
    arguments: ["Hi\n ", "Hi\n\t", "Hi\r\n \t", "Hi\n  “", "Hi\n\t("])
  func indentation(before: String) {
    let proxy = FakeProxy()
    proxy.before = before
    #expect(KeyboardAutoCase.preferredCase(for: proxy) == .uppercased)
  }

  @Test("Horizontal whitespace within a sentence does not capitalize", arguments: ["Hi ", "Hi\t", "said  “"])
  func withinSentence(before: String) {
    #expect(!KeyboardAutoCase.startsSentence(before: before))
  }

  @Test(
    "CLDR non-sentence abbreviations do not trigger sentence capitalization",
    arguments: [
      "E.g. ", "i.e. ", "Vs. ", "Etc. ", "(e.g. ", "Apples, pears, etc. ", "Approx. ", "Dept. ", "U.S. ", "Ph.D. ",
      "P.M. ",
    ])
  func nonSentenceAbbreviations(before: String) {
    #expect(!KeyboardAutoCase.startsSentence(before: before))
  }

  @Test(
    "Common English words ending a sentence before a period still capitalize the next sentence",
    arguments: ["Oh no. ", "Wait a min. ", "Hit the max. ", "Talk to Ed. ", "Ate a fig. "])
  func commonWordsAfterPeriodStartSentence(before: String) {
    #expect(KeyboardAutoCase.startsSentence(before: before))
  }

  @Test("A sentence starts after its closing mark and a space, or where only spaces come first")
  func sentenceStarts() {
    for before in ["Hi! ", "Why? ", "Hi. ", "  "] {
      #expect(KeyboardAutoCase.startsSentence(before: before), "after “\(before)”")
    }
    #expect(!KeyboardAutoCase.startsSentence(before: "Hi."))
  }

  @Test("Titles ending in a period still capitalize the following name", arguments: ["Dr. ", "Mr. ", "Mrs. "])
  func titleAbbreviations(before: String) {
    #expect(KeyboardAutoCase.startsSentence(before: before))
  }

  @Test(
    "Double Space can finish a word, a quote, a percentage, an ellipsis, an em-dash, or an emoji",
    arguments: ["hello ", "42 ", "‘Hi’ ", "[Hi] ", "100% ", "Wait… ", "Wait— ", "🤝 ", "❤️ ", "👩🏽‍💻 "])
  func doubleSpace(before: String) {
    let proxy = FakeProxy()
    proxy.before = before
    #expect(KeyboardAutoCase.shouldInsertPeriodOnDoubleSpace(in: proxy))
    proxy.selected = "selected"
    #expect(!KeyboardAutoCase.shouldInsertPeriodOnDoubleSpace(in: proxy))
    proxy.selected = nil
    proxy.isSecureTextEntry = true
    #expect(!KeyboardAutoCase.shouldInsertPeriodOnDoubleSpace(in: proxy))
  }

  @Test(
    "Double Space leaves punctuation and indentation alone",
    arguments: ["", " ", "  ", "Hi. ", "Hi! ", "Why? ", "Hi, "])
  func literalSpaces(before: String) {
    let proxy = FakeProxy()
    proxy.before = before
    #expect(!KeyboardAutoCase.shouldInsertPeriodOnDoubleSpace(in: proxy))
  }
  @Test("Double Space stays off in URL and email fields", arguments: [UIKeyboardType.URL, .emailAddress])
  func doubleSpaceDisabledForURLAndEmail(type: UIKeyboardType) {
    let proxy = FakeProxy()
    proxy.keyboardType = type
    proxy.before = "example "
    #expect(!KeyboardAutoCase.shouldInsertPeriodOnDoubleSpace(in: proxy))
  }

  @Test(
    "Word capitalization triggers after opening punctuation, apostrophes, and slashes, not hyphens",
    arguments: ["", "John ", "John\n", "(", "“", "O'", "O’", "John/"])
  func wordCapitalization(before: String) {
    let proxy = FakeProxy()
    proxy.autocapitalizationType = .words
    proxy.before = before
    #expect(KeyboardAutoCase.preferredCase(for: proxy) == .uppercased)
  }

  @Test("Word capitalization stays lowercase after a hyphen, matching stock iOS")
  func wordCapitalizationHyphen() {
    let proxy = FakeProxy()
    proxy.autocapitalizationType = .words
    proxy.before = "Jean-"
    #expect(KeyboardAutoCase.preferredCase(for: proxy) == .lowercased)
  }

  @Test("ContextSnapshot detects external text and cursor changes")
  func contextSnapshot() {
    let proxy = FakeProxy()
    proxy.before = "Hello"
    let first = KeyboardAutoCase.ContextSnapshot(proxy: proxy)
    #expect(first == KeyboardAutoCase.ContextSnapshot(proxy: proxy))
    proxy.selected = "Hello"
    #expect(first != KeyboardAutoCase.ContextSnapshot(proxy: proxy))
    proxy.selected = nil
    proxy.before = ""
    proxy.after = "Hello"
    #expect(first != KeyboardAutoCase.ContextSnapshot(proxy: proxy))
  }
}
