import Testing

@testable import BlurtiOSCore

@Suite("Keyboard vocabulary")
struct KeyboardVocabularyTests {
  @Test("ignores blank keys or values and enforces name and shortcut rules")
  func filtering() {
    let vocab = KeyboardVocabulary([
      LexiconEntry(userInput: "", documentText: "Hello"),
      LexiconEntry(userInput: "blank", documentText: ""),
      LexiconEntry(userInput: "Alice", documentText: "Alice"),
      LexiconEntry(userInput: "bob", documentText: "bob"),
      LexiconEntry(userInput: "aB", documentText: "aB"),
      LexiconEntry(userInput: "O'Neil", documentText: "O'Neil"),
      LexiconEntry(userInput: "omw", documentText: "On my way"),
      LexiconEntry(userInput: "sig", documentText: "Best,\nAlex"),
      LexiconEntry(userInput: "lead", documentText: " hello"),
      LexiconEntry(userInput: "trail", documentText: "hello "),
    ])

    #expect(vocab.shortcut("") == nil)
    #expect(vocab.shortcut("blank") == nil)

    #expect(vocab.contains("alice"))
    #expect(!vocab.contains("bob"))
    #expect(!vocab.contains("ab"))
    #expect(!vocab.contains("o'neil"))

    #expect(vocab.shortcut("omw") == "On my way")
    #expect(vocab.shortcut("sig") == nil)
    #expect(vocab.shortcut("lead") == " hello")
    #expect(vocab.shortcut("trail") == nil)
  }

  @Test("completes names from three-letter prefixes in order without returning an exact match")
  func completion() {
    let vocab = KeyboardVocabulary([
      LexiconEntry(userInput: "Ali", documentText: "Ali"),
      LexiconEntry(userInput: "Alice", documentText: "Alice"),
      LexiconEntry(userInput: "Alicia", documentText: "Alicia"),
      LexiconEntry(userInput: "Alimony", documentText: "Alimony"),
    ])

    #expect(vocab.completion("al") == nil)
    #expect(vocab.completion("ali") == "Alice")
    #expect(vocab.completion("alix") == nil)
  }
}
