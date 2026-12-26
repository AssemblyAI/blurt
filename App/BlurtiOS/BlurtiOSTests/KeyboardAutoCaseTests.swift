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
    "Double Space can finish a word, a quote, a percentage or an emoji",
    arguments: ["hello ", "42 ", "‘Hi’ ", "[Hi] ", "100% ", "🤝 ", "❤️ ", "👩🏽‍💻 "])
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
    "Word capitalization triggers after opening punctuation, hyphens, and slashes",
    arguments: ["", "John ", "John\n", "(", "“", "Jean-", "John/"])
  func wordCapitalization(before: String) {
    let proxy = FakeProxy()
    proxy.autocapitalizationType = .words
    proxy.before = before
    #expect(KeyboardAutoCase.preferredCase(for: proxy) == .uppercased)
  }

  @Test("ContextSnapshot detects external text and cursor changes")
  func contextSnapshot() {
    let proxy = FakeProxy()
    proxy.before = "Hello"
    let first = KeyboardAutoCase.ContextSnapshot(proxy: proxy)
    #expect(first == KeyboardAutoCase.ContextSnapshot(proxy: proxy))
    proxy.before = ""
    proxy.after = "Hello"
    #expect(first != KeyboardAutoCase.ContextSnapshot(proxy: proxy))
  }
}
