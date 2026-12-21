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
    #expect(model.predict("On my ")?.words == ["way", "mission", "computer"])
    #expect(model.predict("I’m going to the ")?.words == ["gym", "beach", "mall"])
    #expect(model.predict("I'd love to ")?.words == ["see", "go", "be"])
    #expect(model.predict("Thank you ")?.words == ["i", "for", "so"])
    #expect(model.predict("243 https://example.org alex@example.org <placeholder> ") == nil)
    let suffix = "I wanted to know what you think about the way we work "
    #expect(model.predict("yesterday " + suffix)?.words == model.predict(suffix)?.words)
  }

  @Test("The packed attention layers match the independent reference across the full window")
  func scores() throws {
    let model = try #require(KeyboardSuggestions.testModel)
    let output = try #require(model.predict("I wanted to know what you think about the way we work "))
    // Computed with the packed weights, a triangular mask and float32 NumPy operations.
    let home = try #require(output.score("home"))
    let about = try #require(output.score("about"))
    #expect(abs(home - (-9.495203)) < 0.001)
    #expect(abs(about - (-4.401296)) < 0.001)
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
    #expect(bar.choices == ["gym", "beach", "mall"])
    #expect(bar.choices(capsLocked: true) == ["GYM", "BEACH", "MALL"])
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

  @Test("The edit Transformer uses the following token and preserves a valid alternative")
  func editScores() throws {
    let model = try #require(KeyboardSuggestions.testModel)
    for (prefix, next, expected) in [("out ", "town", true), ("ask ", "needed", false)] {
      let score = model.editScore(
        after: prefix, typed: "if", proposed: "of", following: next, prediction: model.predict(prefix)
      )
      #expect((score >= EditVerifier.revisitThreshold) == expected)
    }
    let value = model.editScore(
      after: "a ", typed: "toy", proposed: "you", following: "car", prediction: model.predict("a ")
    )
    #expect(value < EditVerifier.boundaryThreshold)
    #expect(!EditVerifier.accepts(1, misspelled: false, candidate: "of", word: "if"))
    #expect(EditVerifier.accepts(1, misspelled: true, candidate: "the", word: "teh"))
    #expect(!EditVerifier.accepts(.nan, misspelled: true, candidate: "the", word: "teh"))
  }

  @Test("Swap evidence stays within the trained range of frequency ratios")
  func swaps() throws {
    let model = try #require(KeyboardSuggestions.testModel)
    let score = model.editScore(
      after: "Type ", typed: "teh", proposed: "the", following: "", prediction: model.predict("Type ")
    )
    #expect(score >= EditVerifier.boundaryThreshold)
    let ids = ["centre": 2_306, "center": 1_018]
    let input = EditFeatures("centre", ids: ids)
    let other = EditFeatures("center", ids: ids)
    // The swap channel precedes the proposal score and the edit shape.
    #expect(input.compared(to: other, prediction: nil, hasRight: false)[22] == 0)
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

  @Test("A standalone predictor can score training data but cannot accept edits")
  func missingVerifier() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    for name in ["words.txt", "nextword.safetensors"] {
      try FileManager.default.copyItem(at: keyboardFolder().appending(path: name), to: folder.appending(path: name))
    }
    let model = try NextWordCPU(folder: folder)
    #expect(model.predict("on my ")?.words.first == "way")
    let score = model.editScore(after: "", typed: "teh", proposed: "the", following: "", prediction: nil)
    #expect(score == -.infinity)
  }

  @Test("Truncation is rejected before matrix access")
  func truncated() throws {
    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    try Data([0]).write(to: file)
    #expect(throws: CocoaError.self) { try PackedTransformer(file) }
    let weights = try Data(contentsOf: keyboardFolder().appending(path: "nextword.safetensors"))
    // A previous-generation model has the same vocabulary but incompatible layers.
    let marker = try #require(weights.range(of: Data("blurt-causal-v2".utf8)))
    var incompatible = weights
    incompatible[marker.lowerBound] = 0x58
    try incompatible.write(to: file)
    #expect(throws: CocoaError.self) { try PackedTransformer(file) }
    // The projection out of the blocks follows the word vectors in the file.
    try weights.dropLast(60_000).write(to: file)
    let header = try PackedTransformer(file)
    #expect(throws: CocoaError.self) { try header.vocabulary() }
  }
}
