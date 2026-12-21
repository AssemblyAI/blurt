import Foundation
import Testing

@testable import BlurtiOSCore

@MainActor
@Suite("Bundled next-word model")
struct NextWordTests {
  private func keyboardFolder() throws -> URL {
    let plugins = try #require(Bundle.main.builtInPlugInsURL)
    return plugins.appending(path: "BlurtKeyboard.appex/NextWord")
  }

  @Test("The extension contains the matching model and vocabulary")
  func predictions() throws {
    let model = try #require(KeyboardSuggestions.testModel)
    #expect(model.predict("On my ")?.words == ["way", "phone", "own"])
    #expect(model.predict("I’m going to the ")?.words == ["gym", "beach", "library"])
    #expect(model.predict("I'd love to ")?.words == ["see", "go", "have"])
    #expect(model.predict("Thank you ")?.words == ["i", "for", "so"])
    #expect(model.predict("243 https://example.org alex@example.org <placeholder> ") == nil)
    let suffix = "I wanted to know what you think about the way we work "
    #expect(model.predict("yesterday " + suffix)?.words == model.predict(suffix)?.words)
  }

  @Test("Scores match the Python Core ML runtime across the full window")
  func scores() throws {
    let model = try #require(KeyboardSuggestions.testModel)
    let output = try #require(model.predict("I wanted to know what you think about the way we work "))
    // Computed from the same model package with coremltools. Core ML works in
    // half precision, so two runtimes agree to within a tenth on scores this far apart.
    let home = try #require(output.score("home"))
    let about = try #require(output.score("about"))
    #expect(abs(home - (-10.065430)) < 0.1)
    #expect(abs(about - (-3.660156)) < 0.1)
  }

  @Test("Plain English and filtered prefixes give the same scores for the same tokens")
  func tokenization() throws {
    let model = try #require(KeyboardSuggestions.testModel)
    let reference = try #require(model.predict("on my "))
    for prefix in [
      "   ON  My  ", "on, my!", "on\tmy\n", "on <hidden name> my ", "on me@example.org my ",
      "on 4words my ", "on www.example.org my ", "on https://example.org my ",
    ] {
      let result = try #require(model.predict(prefix))
      #expect(result.words == reference.words)
      #expect(result.scores == reference.scores)
    }
    #expect(model.predict("   ") == nil)
    #expect(model.predict("I’m going ")?.scores == model.predict("I'm going ")?.scores)
  }

  @Test("Word boundaries use the model once available and keep field and privacy rules")
  func boundary() {
    let proxy = FakeProxy()
    let bar = KeyboardSuggestions()
    proxy.before = "I'm going to the "
    bar.typed(in: proxy, terms: [])
    #expect(bar.choices == EnglishUsage.shared.nextWords(after: proxy.before))
    bar.reset()
    bar.predictor = KeyboardSuggestions.testModel
    bar.typed(in: proxy, terms: [])
    #expect(bar.choices == ["gym", "beach", "library"])
    #expect(bar.choices(capsLocked: true) == ["GYM", "BEACH", "LIBRARY"])
    #expect(bar.choose("gym", in: proxy))
    #expect(proxy.before == "I'm going to the gym ")
    proxy.before = "Thank you "
    bar.typed(in: proxy, terms: [])
    #expect(bar.choices == ["I", "for", "so"])
    proxy.autocorrectionType = .no
    bar.typed(in: proxy, terms: [])
    #expect(bar.choices.isEmpty)
  }

  @Test("A likely swap beats a short dictionary substitution and can be undone")
  func transposition() throws {
    let bar = KeyboardSuggestions()
    let proxy = FakeProxy()
    let model = try #require(KeyboardSuggestions.testModel)
    bar.predictor = model
    bar.spellingOverride = { _ in (["to", "it", "of"], ["otherwise", "other"]) }
    proxy.before = "Get back "
    bar.typed(in: proxy, terms: [])
    proxy.before += "ot"
    bar.typed(in: proxy, terms: [])
    #expect(bar.correction == "to")
    #expect(bar.choices.prefix(2) == ["ot", "to"])
    bar.correct(before: " ", in: proxy)
    proxy.insertText(" ")
    #expect(proxy.before == "Get back to ")
    proxy.backspace(with: bar)
    #expect(bar.choose("ot", in: proxy))
    #expect(proxy.before == "Get back ot")
    bar.typed(in: proxy, terms: ["ot"])
    #expect(bar.correction == nil)
    let unrelated = try #require(model.predict("I wanted a "))
    #expect(unrelated.preferred("ot", guesses: ["to"], replacing: nil) == nil)
  }

  @Test("An approved spelling needs strong contextual support before Space accepts a change")
  func acceptedSpelling() throws {
    let model = try #require(KeyboardSuggestions.testModel)
    let likely = try #require(model.predict("Thanks "))
    #expect(likely.alternative(to: "fir", guess: "for") == "for")
    #expect(likely.alternative(to: "Fir", guess: "for") == nil)
    #expect(likely.alternative(to: "first", guess: "for") == nil)
    let close = NextWordCPU.Prediction(words: ["for"], ids: ["for": 1, "fir": 2], scores: [0, 8, 4], peak: 8)
    #expect(close.alternative(to: "fir", guess: "for") == "for")
    #expect(close.alternative(to: "for", guess: "fir") == nil)
    #expect(close.score("unlisted") == nil)
  }

  @Test("A known word changes only by an apostrophe, and a flagged word takes its fix")
  func acceptance() {
    typealias Input = KeyboardSuggestions.Input
    #expect(Input.differsByApostrophe("we're", "were"))
    #expect(Input.differsByApostrophe("I’m", "im"))
    #expect(!Input.differsByApostrophe("of", "if"))
  }

  @Test("Context ranks spelling edits outside the top three and requires a margin to override a fix")
  func alternatives() {
    let scores = NextWordCPU.Prediction(
      words: ["a", "the", "my"],
      ids: ["read": 1, "rear": 2, "reap": 3, "our": 4],
      scores: [0, 7, 2, 6, 9],
      peak: 10
    )
    #expect(scores.preferred("reaf", guesses: ["read", "rear"], replacing: "rear") == "read")
    #expect(scores.preferred("reaf", guesses: ["read", "reap"], replacing: "reap") == nil)
    #expect(scores.preferred("reaf", guesses: ["our"], replacing: nil) == nil)
    #expect(scores.preferred("Reaf", guesses: ["read"], replacing: nil) == nil)
    #expect(scores.preferred("reaf", guesses: ["read"], replacing: "Reef") == nil)
  }

  @Test("A missing space needs the exact split, the right context and an unprotected word")
  func split() {
    let bar = KeyboardSuggestions.withModels()
    let proxy = FakeProxy()
    bar.spellingOverride = { _ in (["me-back", "megabuck", "me back"], []) }
    proxy.before = "Can you call meback"
    bar.typed(in: proxy, terms: [])
    #expect(bar.correction == "me back")
    proxy.before = "Thank you meback"
    bar.typed(in: proxy, terms: [])
    #expect(bar.correction == nil)
    proxy.before = "Can you call meback"
    bar.typed(in: proxy, terms: ["meback"])
    #expect(bar.correction == nil)
    bar.reset()
    proxy.after = " today"
    bar.typed(in: proxy, terms: [])
    #expect(bar.correction == nil)
  }

  @Test("A folder without the compiled model, or with a wrong vocabulary, does not load")
  func incomplete() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let words = try keyboardFolder().appending(path: "words.txt")
    try FileManager.default.copyItem(at: words, to: folder.appending(path: "words.txt"))
    #expect(throws: (any Error).self) { try NextWordCPU(folder: folder) }
    try Data("<unk>\nthe\n".utf8).write(to: folder.appending(path: "words.txt"))
    #expect(throws: CocoaError.self) { try NextWordCPU(folder: folder) }
  }

  @Test("The same words give the same scores on every call")
  func repeatable() throws {
    let model = try #require(KeyboardSuggestions.testModel)
    let first = try #require(model.predict("see you at the "))
    for _ in 0..<200 {
      let again = try #require(model.predict("see you at the "))
      #expect(again.scores == first.scores)
      #expect(model.predict("thanks for ")?.words != first.words)
    }
  }
}
