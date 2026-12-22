import Foundation
import Testing

@testable import BlurtiOSCore

/// Types whole phrases key by key through the bundled model, as the keyboard does.
@MainActor
@Suite("Phrases typed through the suggestion bar")
struct KeyboardCorrectionTests {
  private static let model: NextPiece? = {
    guard let plugins = Bundle.main.builtInPlugInsURL else {
      return nil
    }
    return try? NextPiece(folder: plugins.appending(path: "BlurtKeyboard.appex/NextWord"))
  }()

  private func typing(_ keys: String) throws -> String {
    let proxy = FakeProxy()
    proxy.autocapitalizationType = .none
    let bar = KeyboardSuggestions()
    let loaded: NextPiece = try #require(Self.model)
    bar.predictor = loaded
    for key in keys + " " {
      if key == " " { bar.correct(before: " ", in: proxy) }
      proxy.insertText(String(key))
      bar.typed(in: proxy, terms: [])
    }
    return proxy.before.trimmingCharacters(in: .whitespaces)
  }

  @Test(
    "Space repairs a slip, a missing apostrophe and a missed Space",
    arguments: [
      ("What are you doign", "What are you doing"),
      ("dont firget me", "don’t forget me"),
      ("whats teh plan", "what’s the plan"),
      ("we needvto go", "we need to go"),
      ("happybirthday friend", "happy birthday friend"),
      ("see youlater", "see you later"),
    ])
  func repairs(keys: String, expected: String) throws {
    #expect(try typing(keys) == expected)
  }

  @Test("A long word on no list, one slip from a real word, is corrected")
  func mendsLongWords() throws {
    #expect(try typing("its relevant to the galatic authentiation") == "its relevant to the galactic authentication")
    #expect(try typing("see you tommorow morning") == "see you tomorrow morning")
  }

  @Test(
    "The word after a real word can show it was the wrong one",
    arguments: [
      ("we went form the store", "we went from the store"),
      ("he has bean very busy", "he has been very busy"),
      ("we will meat you there", "we will meet you there"),
    ])
  func looksBack(keys: String, expected: String) throws {
    #expect(try typing(keys) == expected)
  }

  @Test(
    "Looking back leaves a real word that fits alone",
    arguments: ["fill in the form today", "this is too much work", "she bought meat for dinner"])
  func looksBackAndKeeps(keys: String) throws {
    #expect(try typing(keys) == keys)
  }

  @Test("Backspace after a look-back offers both words as they were typed")
  func looksBackAndRestores() throws {
    let proxy = FakeProxy()
    proxy.autocapitalizationType = .none
    let bar = KeyboardSuggestions()
    let loaded: NextPiece = try #require(Self.model)
    bar.predictor = loaded
    for key in "we went form the" {
      if key == " " { bar.correct(before: " ", in: proxy) }
      proxy.insertText(String(key))
      bar.typed(in: proxy, terms: [])
    }
    bar.correct(before: " ", in: proxy)
    proxy.insertText(" ")
    bar.typed(in: proxy, terms: [])
    #expect(proxy.before == "we went from the ")
    proxy.backspace(with: bar)
    #expect(bar.restoration == "form the")
    #expect(bar.choose("form the", in: proxy))
    #expect(proxy.before == "we went form the")
  }

  @Test(
    "Space leaves correct text alone, compound and technical words included",
    arguments: [
      "see you at the gym tomorrow", "the dataset is in the backend", "open the changelog on github",
      "its cold and we were late", "thank you for the birthday card",
    ])
  func keeps(keys: String) throws {
    #expect(try typing(keys) == keys)
  }

  /// A bar on the bundled model with `text` already in the field.
  private func bar(after text: String, terms: [String] = []) throws -> (KeyboardSuggestions, FakeProxy) {
    let proxy = FakeProxy()
    proxy.autocapitalizationType = .none
    let bar = KeyboardSuggestions()
    let loaded: NextPiece = try #require(Self.model)
    bar.predictor = loaded
    proxy.before = text
    bar.typed(in: proxy, terms: terms)
    return (bar, proxy)
  }

  @Test("Backspace after a correction offers what was typed, and a tap restores it")
  func undo() throws {
    let (bar, proxy) = try bar(after: "what are you doign")
    #expect(bar.correction == "doing")
    #expect(bar.choices.first == "doign")
    bar.correct(before: " ", in: proxy)
    proxy.insertText(" ")
    bar.typed(in: proxy, terms: [])
    #expect(proxy.before == "what are you doing ")
    proxy.backspace(with: bar)
    #expect(bar.restoration == "doign")
    #expect(bar.choose("doign", in: proxy))
    #expect(proxy.before == "what are you doign")
  }

  @Test("Tapping the quoted word keeps it, and punctuation after a tap takes the space back")
  func keep() throws {
    let (bar, proxy) = try bar(after: "what are you doign")
    #expect(bar.choose("doign", in: proxy))
    #expect(proxy.before == "what are you doign ")
    bar.correct(before: "?", in: proxy)
    #expect(proxy.before == "what are you doign")
  }

  @Test("A key term, a capitalized name and text before other text are left alone")
  func protected() throws {
    #expect(try bar(after: "what are you doign", terms: ["Doign"]).0.correction == nil)
    #expect(try bar(after: "i met Doign").0.correction == nil)
    let (bar, proxy) = try bar(after: "what are you doign")
    proxy.before = "what were you doign"
    bar.correct(before: " ", in: proxy)
    #expect(proxy.before == "what were you doign")
    bar.invalidateIfMoved(in: proxy)
    #expect(bar.choices.isEmpty)
  }

  @Test("After a space the bar offers whole next words, or none when the model is unsure")
  func nextWords() throws {
    let (sure, _) = try bar(after: "thank you so ")
    #expect(sure.choices.first == "much")
    let (bar, _) = try bar(after: "the ")
    #expect(bar.choices.count <= 3)
    #expect(bar.correction == nil)
  }
}
