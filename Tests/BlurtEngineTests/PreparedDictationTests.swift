import Testing

@testable import BlurtEngine

@Suite("Prepared dictation")
struct PreparedDictationTests {
  @Test("only the insertion keeps the outer whitespace and only the spoken words prime future requests")
  func shortcut() throws {
    let shortcut = TextShortcut(trigger: "my handle", expansion: "@blurt")
    let result = try #require(PreparedDictation("  My handle.\n", shortcuts: [shortcut]))
    #expect(result.expanded == "  @blurt\n")
    #expect(result.text == "@blurt")
    #expect(result.spoken == "My handle.")
  }

  @Test("blank speech and empty replacements produce no delivery")
  func empty() {
    #expect(PreparedDictation(" \n", shortcuts: []) == nil)
    let shortcut = TextShortcut(trigger: "empty", expansion: " ")
    #expect(PreparedDictation("Empty.", shortcuts: [shortcut]) == nil)
  }
}
