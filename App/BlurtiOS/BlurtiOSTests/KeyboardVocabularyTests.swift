import Foundation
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
    #expect(vocab.shortcut("sig") == "Best,\nAlex")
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

  @MainActor
  @Test("Opening the keyboard loads its model and the phone's word list before any key")
  func opening() async throws {
    let store = SharedStore.scratch()
    let date = Date(timeIntervalSince1970: 1)
    store.write([LexiconEntry(userInput: "Lee", documentText: "Lee")], forKey: BlurtShared.Key.lexicon)
    store.lexiconRefreshedAt = date
    let plugins = try #require(Bundle.main.builtInPlugInsURL)
    let model = try NextPiece(folder: plugins.appending(path: "BlurtKeyboard.appex/NextWord"))
    let suggestions = KeyboardSuggestions()
    suggestions.loadPredictor = { model }
    suggestions.prepare(store: store)
    #expect(await until { suggestions.predictor != nil && suggestions.lexiconDate == date })
    #expect(suggestions.vocabulary.contains("lee"))
    #expect(suggestions.dictationNames == ["Lee"])
  }

  @MainActor
  @Test("Opening without Full Access asks the phone for its word list again")
  func openingWithoutStore() {
    let suggestions = KeyboardSuggestions()
    suggestions.hasLoadedLexicon = true
    suggestions.applyLexicon([LexiconEntry(userInput: "Lee", documentText: "Lee")])
    suggestions.prepare(store: nil)
    #expect(!suggestions.vocabulary.contains("lee"))
    #expect(!suggestions.hasLoadedLexicon)
  }

  @MainActor
  @Test("A refresh signalled while the keyboard is open replaces the word list")
  func refreshSignal() async {
    let store = SharedStore.scratch()
    let suggestions = KeyboardSuggestions()
    suggestions.prepare(store: store)
    #expect(suggestions.lexiconDate == nil)
    let date = Date(timeIntervalSince1970: 2)
    store.write([LexiconEntry(userInput: "Pat", documentText: "Pat")], forKey: BlurtShared.Key.lexicon)
    store.lexiconRefreshedAt = date
    store.post(BlurtShared.Signal.lexicon)
    #expect(await until { suggestions.lexiconDate == date })
    #expect(suggestions.vocabulary.contains("pat"))
  }

  @MainActor
  @Test("Saved terms follow each edit of the list, and need Full Access")
  func savedTerms() {
    let store = SharedStore.scratch()
    let suggestions = KeyboardSuggestions()
    #expect(suggestions.savedTerms(in: store).isEmpty)
    store.keyTerms = ["Blurt", "Lee"]
    #expect(suggestions.savedTerms(in: store) == ["Blurt", "Lee"])
    store.keyTerms = ["Blurt"]
    #expect(suggestions.savedTerms(in: store) == ["Blurt"])
    #expect(suggestions.savedTerms(in: nil).isEmpty)
  }
}
