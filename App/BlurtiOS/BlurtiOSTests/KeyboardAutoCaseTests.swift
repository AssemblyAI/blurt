import BlurtiOSCore
import Testing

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
}
