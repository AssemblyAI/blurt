import Testing
import UIKit

@testable import BlurtiOSCore

@MainActor
@Suite("Typing predictions")
struct KeyboardPredictionTests {
  private let proxy = FakeProxy()
  private let bar = KeyboardSuggestions.withModels()

  @Test("The first letter offers completions without corrections or a saved-term scan")
  func firstLetter() {
    proxy.before = "📝 On my w"
    bar.spellingOverride = { _ in (["we"], ["way", "watch"]) }
    bar.typed(in: proxy, terms: ["Wednesday"])
    #expect(bar.choices == ["w", "way", "watch"])
    #expect(bar.correction == nil)
    bar.choose("way", in: proxy)
    #expect(proxy.before == "📝 On my way ")
  }

  @Test("Saved suggestions track edits to Words and loss of Full Access between keys")
  func liveTerms() {
    let store = SharedStore.scratch()
    let model = KeyboardModel(store: store)
    model.hasFullAccess = true
    model.proxyOverride = proxy
    model.suggestions.spellingOverride = { _ in ([], []) }
    store.keyTerms = ["Figma Studio", " Figma ", "figma"]
    proxy.before = "fi"
    model.hostEdited()
    #expect(model.suggestions.choices == ["fi", "Figma"])
    proxy.insertText("g")
    model.hostEdited()
    #expect(model.suggestions.choices == ["fig", "Figma"])
    store.keyTerms = ["FIGMENT"]
    proxy.insertText("m")
    model.hostEdited()
    #expect(model.suggestions.choices == ["figm", "FIGMENT"])
    model.hasFullAccess = false
    proxy.insertText("e")
    model.hostEdited()
    #expect(model.suggestions.choices == ["figme"])
  }

  @Test("Short corrections require nearby keys and preserve initials and close completions")
  func shortWords() {
    for (word, guess, completion, accepted) in [
      ("ni", "no", "night", true), ("wo", "so", "wondering", true), ("tge", "the", "", true),
      ("thw", "the", "thwart", true), ("wa", "we", "walk", false), ("kn", "in", "know", false),
      ("fo", "do", "for", false), ("hel", "hey", "hello", false),
    ] {
      proxy.before = word
      bar.spellingOverride = { _ in ([guess], completion.isEmpty ? [] : [completion]) }
      bar.typed(in: proxy, terms: [])
      #expect(bar.correction == (accepted ? guess : nil))
    }
  }

  @Test("Low-ranked completions don't suppress a short correction")
  func shortContext() {
    proxy.before = "I was wo"
    bar.spellingOverride = { _ in (["so"], ["wondering", "working", "worried", "won"]) }
    bar.typed(in: proxy, terms: [])
    #expect(bar.choices == ["wo", "so", "wondering"])
  }

  @Test("A corrected word can extend into the third slot")
  func continuation() {
    proxy.before = "woukd"
    bar.spellingOverride = { word in word == "would" ? ([], ["would", "wouldn't"]) : (["would"], []) }
    bar.typed(in: proxy, terms: [])
    #expect(bar.choices == ["woukd", "would", "wouldn’t"])
    bar.choose("wouldn’t", in: proxy)
    #expect(proxy.before == "wouldn’t ")
  }

  @Test("Capitalizing I respects saved words and explicit apostrophes stay in the completion")
  func pronoun() {
    proxy.before = "i"
    bar.spellingOverride = { _ in ([], ["I", "it"]) }
    bar.typed(in: proxy, terms: [])
    #expect(bar.correction == "I")
    bar.reset()
    bar.typed(in: proxy, terms: ["i"])
    #expect(bar.correction == nil)
    proxy.before = "I’l"
    bar.spellingOverride = { _ in ([], ["I'll"]) }
    bar.typed(in: proxy, terms: [])
    bar.choose("I’ll", in: proxy)
    #expect(proxy.before == "I’ll ")
  }

  @Test("A fragment keeps its letters against a shorter word, and takes a close guess")
  func partial() {
    proxy.before = "bec"
    bar.spellingOverride = { _ in (["be"], ["because"]) }
    bar.typed(in: proxy, terms: [])
    #expect(bar.choices == ["bec", "because", "be"])
    #expect(bar.correction == nil)
    bar.correct(before: " ", in: proxy)
    #expect(proxy.before == "bec")
    proxy.before = "tomor"
    bar.spellingOverride = { _ in (["tumor"], ["tomorrow"]) }
    bar.typed(in: proxy, terms: [])
    #expect(bar.choices == ["tomor", "tumor", "tomorrow"])
    #expect(bar.correction == "tumor")
  }

  @Test("Tapping a prediction continues the sentence and punctuation replaces only the supplied space")
  func nextWord() {
    proxy.before = "Thank "
    bar.typed(in: proxy, terms: [])
    #expect(bar.choices.first == "you")
    #expect(bar.correction == nil)
    bar.choose("you", in: proxy)
    #expect(proxy.before == "Thank you ")
    #expect(bar.choices.contains("for"))
    bar.choose("for", in: proxy)
    bar.correct(before: "!", in: proxy)
    proxy.insertText("!")
    #expect(proxy.before == "Thank you for!")
  }

  @Test("Next words follow the field's capitalization until the user types a letter")
  func nextWordCase() {
    proxy.before = "Thank "
    bar.typed(in: proxy, terms: [])
    #expect(bar.choices.first == "you")
    proxy.autocapitalizationType = .words
    #expect(!bar.choose("you", in: proxy))
    #expect(proxy.before == "Thank ")
    bar.typed(in: proxy, terms: [])
    #expect(bar.choices == ["You", "Goodness", "God"])
    #expect(bar.choose("You", in: proxy))
    #expect(proxy.before == "Thank You ")
    proxy.before = "Good m"
    bar.spellingOverride = { _ in ([], ["morning"]) }
    bar.typed(in: proxy, terms: [])
    #expect(bar.choices == ["m", "morning"])
    proxy.autocapitalizationType = .allCharacters
    proxy.before = "THANK "
    bar.typed(in: proxy, terms: [])
    #expect(bar.choices.first == "YOU")
  }

  @Test("Sentence starts capitalize the displayed and inserted prediction only in sentence fields")
  func sentenceCase() throws {
    proxy.before = "Hi. "
    proxy.autocapitalizationType = .none
    bar.typed(in: proxy, terms: [])
    let unshifted = try #require(bar.choices.first { $0.first?.isLowercase == true })
    proxy.autocapitalizationType = .sentences
    bar.typed(in: proxy, terms: [])
    let capitalized = unshifted.prefix(1).uppercased() + unshifted.dropFirst()
    #expect(bar.choices.contains(capitalized))
    #expect(bar.choose(capitalized, in: proxy))
    #expect(proxy.before == "Hi. \(capitalized) ")
  }

  @Test("Caps Lock applies to the displayed and inserted next word without changing the typed word")
  func lockedPredictions() {
    proxy.before = "ON MY "
    bar.typed(in: proxy, terms: [])
    #expect(bar.choices(capsLocked: true).first == "WAY")
    #expect(bar.choices(capsLocked: false).first == "way")
    bar.choose("WAY", in: proxy, capsLocked: true)
    #expect(proxy.before == "ON MY WAY ")
    proxy.before = "Hel"
    bar.spellingOverride = { _ in ([], ["hello"]) }
    bar.typed(in: proxy, terms: [])
    #expect(bar.choices(capsLocked: true) == ["Hel", "Hello"])
  }

  @Test("Pending predictions respect cursor, field and privacy changes")
  func moved() {
    for (old, new) in [("On my ", "On the "), ("On my ", "On my way")] {
      proxy.before = old
      bar.typed(in: proxy, terms: [])
      #expect(bar.choices.contains("way"))
      proxy.before = new
      bar.choose("way", in: proxy)
      #expect(proxy.before == new)
    }
    proxy.before = "Thank "
    proxy.autocorrectionType = .no
    bar.typed(in: proxy, terms: [])
    #expect(bar.choices.isEmpty)
    proxy.autocorrectionType = .yes
    proxy.after = "more"
    bar.typed(in: proxy, terms: [])
    #expect(bar.choices.isEmpty)
    proxy.after = ""
    proxy.isSecureTextEntry = true
    bar.typed(in: proxy, terms: [])
    #expect(bar.choices.isEmpty)
  }

  @Test("Name completions follow lexicon order and extend the whole typed prefix")
  func names() {
    let names = ["Alix", "Alice", "Bo", "lowercase", "Alex Smith"]
    let vocabulary = KeyboardVocabulary(names.map { LexiconEntry(userInput: $0, documentText: $0) })
    #expect(vocabulary.completion("al") == nil)
    #expect(vocabulary.completion("ali") == "Alix")
    #expect(vocabulary.completion("alic") == "Alice")
    #expect(vocabulary.completion("alice") == nil)
    #expect(vocabulary.completion("aliz") == nil)
    #expect(!vocabulary.contains("lowercase"))
    #expect(!vocabulary.contains("alex smith"))
  }

  @Test("Shortcuts require a key and a nonempty single line without trailing space")
  func shortcuts() {
    let vocabulary = KeyboardVocabulary([
      LexiconEntry(userInput: "", documentText: "Missing key"),
      LexiconEntry(userInput: "blank", documentText: ""),
      LexiconEntry(userInput: "space", documentText: "Trailing "),
      LexiconEntry(userInput: "lines", documentText: "Two\nlines"),
      LexiconEntry(userInput: "sig", documentText: " — Pat"),
    ])
    for invalid in ["", "blank", "space", "lines"] {
      #expect(vocabulary.shortcut(invalid) == nil)
    }
    #expect(vocabulary.shortcut("sig") == " — Pat")
  }

  @Test("The supplementary lexicon protects names and offers shortcuts by explicit tap")
  func personal() {
    let store = SharedStore.scratch()
    KeyboardLexicon.handOver(
      [
        LexiconEntry(userInput: "Alix", documentText: "Alix"),
        LexiconEntry(userInput: "omw", documentText: "On my way!"),
      ], to: store
    )
    bar.prepare(store: store)
    bar.spellingOverride = { _ in (["Alex"], ["alike"]) }
    proxy.before = "Hi Ali"
    bar.typed(in: proxy, terms: [])
    #expect(bar.choices == ["Ali", "Alike", "Alix"])
    proxy.before = "Hi Alix"
    bar.typed(in: proxy, terms: [])
    #expect(bar.correction == nil)
    proxy.before = "omw"
    bar.typed(in: proxy, terms: [])
    #expect(bar.correction == nil)
    bar.choose("On my way!", in: proxy)
    #expect(proxy.before == "On my way! ")
    bar.prepare(store: nil)
    proxy.before = "omw"
    bar.typed(in: proxy, terms: [])
    #expect(!bar.choices.contains("On my way!"))
  }

  @Test("Undo drops the next-word row and preserves the original spelling")
  func restore() {
    bar.spellingOverride = { _ in (["I'm"], []) }
    proxy.before = "im"
    bar.typed(in: proxy, terms: [])
    bar.correct(before: " ", in: proxy)
    proxy.insertText(" ")
    bar.typed(in: proxy, terms: [])
    #expect(proxy.before == "I’m ")
    #expect(bar.choices.first == "not")
    proxy.backspace(with: bar)
    #expect(bar.choose("im", in: proxy))
    #expect(bar.choices.isEmpty)
    #expect(proxy.before == "im")
  }
}
