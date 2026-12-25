import Foundation
import Testing
import UIKit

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

  static func typing(_ keys: String) throws -> String {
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

  /// A bar on the bundled model with `text` already in the field.
  static func bar(after text: String, terms: [String] = []) throws -> (KeyboardSuggestions, FakeProxy) {
    let proxy = FakeProxy()
    proxy.autocapitalizationType = .none
    let bar = KeyboardSuggestions()
    let loaded: NextPiece = try #require(Self.model)
    bar.predictor = loaded
    proxy.before = text
    bar.typed(in: proxy, terms: terms)
    return (bar, proxy)
  }

  private func typing(_ keys: String) throws -> String {
    try Self.typing(keys)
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
      ("beau tiful day", "beautiful day"),
      ("good luck tom orrow", "good luck tomorrow"),
    ])
  func repairs(keys: String, expected: String) throws {
    #expect(try typing(keys) == expected)
  }

  @Test("Regular inflections of common stems stay protected while doubling typos are still caught")
  func inflectionGuard() throws {
    let loaded = try #require(Self.model)
    #expect(KeyboardSuggestions.Reading.isInflectedReal("faxing", by: loaded, maxRank: 12_000))
    #expect(KeyboardSuggestions.Reading.isInflectedReal("biked", by: loaded, maxRank: 10_000))
    #expect(!KeyboardSuggestions.Reading.isInflectedReal("occured", by: loaded, maxRank: 10_000))
    #expect(!KeyboardSuggestions.Reading.isInflectedReal("begining", by: loaded, maxRank: 10_000))
    #expect(!KeyboardSuggestions.Reading.isInflectedReal("comming", by: loaded, maxRank: 10_000))
  }

  @Test("A long word on no list, one slip from a real word, is corrected")
  func mendsLongWords() throws {
    #expect(try typing("its relevant to the galatic authentiation") == "it’s relevant to the galactic authentication")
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
  func looksBackAndRestores() async throws {
    let proxy = FakeProxy()
    proxy.autocapitalizationType = .none
    let bar = KeyboardSuggestions()
    let loaded: NextPiece = try #require(Self.model)
    bar.predictor = loaded
    for key in "it is to late" {
      if key == " " { bar.correct(before: " ", in: proxy) }
      proxy.insertText(String(key))
      bar.typed(in: proxy, terms: [])
    }
    bar.prepareSpace()
    await bar.spaceTask?.value
    #expect(proxy.before == "it is to late")
    bar.correct(before: " ", in: proxy)
    proxy.insertText(" ")
    bar.typed(in: proxy, terms: [])
    #expect(proxy.before == "it is too late ")
    proxy.backspace(with: bar)
    #expect(bar.restoration == "to late")
    #expect(bar.choose("to late", in: proxy))
    #expect(proxy.before == "it is to late")
  }

  @Test(
    "Space leaves correct text alone, compound and technical words included",
    arguments: [
      "see you at the gym tomorrow", "the dataset is in the backend", "open the changelog on github",
      "wash its paws and we were late", "its fur was soft and warm", "thank you for the birthday card",
      "call you back in 10 mins",
    ])
  func keeps(keys: String) throws {
    #expect(try typing(keys) == keys)
  }

  private func bar(after text: String, terms: [String] = []) throws -> (KeyboardSuggestions, FakeProxy) {
    try Self.bar(after: text, terms: terms)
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

  @Test(
    "Short fragments offer a completion without accepting it on Space",
    arguments: [
      ("hel", "hello"), ("Thank you so mu", "much"), ("I am goin", "going"),
      ("I will let you kno", "know"), ("I will be ther", "there"),
    ])
  func fragments(text: String, completion: String) throws {
    let (bar, proxy) = try bar(after: text)
    #expect(bar.correction == nil)
    #expect(bar.choices.dropFirst().first == completion)
    bar.correct(before: " ", in: proxy)
    #expect(proxy.before == text)
    #expect(bar.choose(completion, in: proxy))
    #expect(proxy.before.hasSuffix(completion + " "))
  }

  @Test(
    "An ambiguous contraction needs support from the sentence",
    arguments: [
      ("I think its", "My dog lost its", "it’s"),
      ("I think ill", "I feel ill", "I’ll"),
      ("I know were", "We were", "we’re"),
    ])
  func ambiguous(change: String, keep: String, marked: String) throws {
    let (automatic, _) = try bar(after: change)
    #expect(automatic.correction == marked)
    #expect(automatic.choices.dropFirst().first == marked)
    let (manual, _) = try bar(after: keep)
    #expect(manual.correction == nil)
    #expect(manual.choices.contains(marked))
  }

  @Test("Space capitalizes the pronoun, and keeping or restoring lowercase still works")
  func pronoun() throws {
    let (automatic, proxy) = try bar(after: "i")
    #expect(automatic.correction == "I")
    #expect(automatic.choices.prefix(2) == ["i", "I"])
    automatic.correct(before: " ", in: proxy)
    proxy.insertText(" ")
    automatic.typed(in: proxy, terms: [])
    #expect(proxy.before == "I ")
    proxy.backspace(with: automatic)
    #expect(automatic.choose("i", in: proxy))
    #expect(proxy.before == "i")
    let (manual, field) = try bar(after: "i")
    #expect(manual.choose("i", in: field))
    #expect(field.before == "i ")
    #expect(try bar(after: "i", terms: ["i"]).0.correction == nil)
    #expect(try bar(after: "a").0.correction == nil)
  }

  @Test("The bar can leave a slot empty instead of guessing at an unrelated word")
  func unrelated() throws {
    #expect(try bar(after: "zzpqxx").0.choices == ["zzpqxx"])
    #expect(try bar(after: "I dont").0.choices == ["dont", "don’t"])
    #expect(try bar(after: "wiht").0.choices == ["wiht", "with", "within"])
  }

  @Test("Focus offers starters and next words without correcting existing text or displacing setup")
  func focus() async throws {
    let rig = KeyboardRig(store: .scratch())
    let bar = rig.model.suggestions
    rig.proxy.hidesEmptyContext = true
    rig.model.contextChanged()
    #expect(!bar.isTyping)
    rig.model.keyboardReady = true
    rig.model.contextChanged()
    #expect(bar.choices == ["I", "The", "I’m"])
    #expect(bar.correction == nil)
    #expect(bar.choose("The", in: rig.proxy))
    #expect(rig.proxy.before == "The ")
    let loaded: NextPiece = try #require(Self.model)
    bar.predictor = loaded
    rig.proxy.before = "thank you so "
    rig.model.contextChanged()
    await bar.pending?.task.value
    #expect(bar.choices.first == "much")
    rig.proxy.before = "thank you so mcuh"
    rig.model.contextChanged()
    #expect(bar.choices.isEmpty)
    #expect(bar.correction == nil)
    rig.proxy.before = ""
    rig.proxy.isSecureTextEntry = true
    rig.model.contextChanged()
    #expect(bar.choices.isEmpty)
    rig.proxy.isSecureTextEntry = false
    rig.proxy.autocorrectionType = .no
    rig.model.contextChanged()
    #expect(bar.choices.isEmpty)
  }
}

extension KeyboardCorrectionTests {
  @Test("holding Delete keeps the typing bar while dropping stale actions and predictions")
  func repeatDelete() async throws {
    let (bar, proxy) = try bar(after: "thank you so mcuh")
    bar.correct(before: " ", in: proxy)
    proxy.insertText(" ")
    bar.typed(in: proxy, terms: [], background: true)
    #expect(bar.showsSlots)
    #expect(bar.choices.isEmpty)
    let pending = try #require(bar.pending?.task)
    bar.reset(forRepeatedDelete: true)
    proxy.before = "thank you "
    bar.offerNextWords(in: proxy)
    await pending.value
    #expect(bar.isTyping)
    #expect(bar.showsSlots)
    #expect(bar.pending == nil)
    #expect(bar.choices.isEmpty)
    #expect(bar.correction == nil)
    #expect(bar.original == nil)
    #expect(bar.restoration == nil)
    bar.typed(in: proxy, terms: [], background: true)
    bar.didDelete()
    await bar.pending?.task.value
    #expect(!bar.choices.isEmpty)
    bar.reset()
    #expect(!bar.showsSlots)
    #expect(!bar.isTyping)
  }

  @Test("Fast punctuation finishes the newest spelling only, and respects protected terms")
  func immediateCommit() throws {
    let (bar, proxy) = try bar(after: "")
    proxy.before = "what are you doig"
    bar.typed(in: proxy, terms: [], background: true)
    proxy.insertText("n")
    bar.typed(in: proxy, terms: [], background: true)
    #expect(bar.choices == ["doign"])
    bar.correct(before: "?", in: proxy)
    #expect(proxy.before == "what are you doing")
    proxy.before = "what are you doign"
    bar.typed(in: proxy, terms: ["Doign"], background: true)
    bar.correct(before: " ", in: proxy)
    #expect(proxy.before == "what are you doign")
  }

  @Test("A previous-word correction is only applied when Space is released in the same field")
  func spacePreparation() async throws {
    let (bar, proxy) = try bar(after: "it is to")
    bar.correct(before: " ", in: proxy)
    proxy.insertText(" late")
    bar.typed(in: proxy, terms: [], background: true)
    bar.prepareSpace()
    await bar.spaceTask?.value
    #expect(proxy.before == "it is to late")
    bar.cancelSpace()
    #expect(bar.spaceTask == nil)
    bar.prepareSpace()
    await bar.spaceTask?.value
    let other = FakeProxy()
    other.before = proxy.before
    bar.correct(before: " ", in: other)
    #expect(other.before == "it is to late")
    #expect(bar.choices.isEmpty)
    #expect(bar.spaceTask == nil)
  }

  @Test("Late rankings cannot displace undo or repopulate the bar after dismissal")
  func lateRanking() async throws {
    let (bar, proxy) = try bar(after: "what are you doign")
    bar.correct(before: " ", in: proxy)
    proxy.insertText(" ")
    bar.typed(in: proxy, terms: [], background: true)
    bar.willDelete(in: proxy)
    proxy.deleteBackward()
    bar.typed(in: proxy, terms: [], background: true)
    bar.didDelete()
    await bar.pending?.task.value
    #expect(bar.choices.first == "doign")
    #expect(bar.correction == nil)
    #expect(bar.choose("doign", in: proxy))
    proxy.insertText("g")
    bar.typed(in: proxy, terms: [], background: true)
    let task = try #require(bar.pending?.task)
    bar.reset()
    await task.value
    #expect(bar.choices.isEmpty)
    #expect(bar.correction == nil)
  }

  @Test("Mid-sentence capitalized rare dictionary proper nouns stay protected on Space")
  func rareProperNounProtected() throws {
    let (bar, proxy) = try bar(after: "Very truly yours, Acme")
    bar.correct(before: " ", in: proxy)
    #expect(proxy.before == "Very truly yours, Acme")
  }
}

extension KeyboardCorrectionTests {
  @Test("Contact prefix completions appear as suggestions without suppressing autocorrect")
  func contactPrefixKeepsAutocorrect() throws {
    let proxy = FakeProxy()
    proxy.autocapitalizationType = .none
    let bar = KeyboardSuggestions()
    let loaded: NextPiece = try #require(Self.model)
    bar.predictor = loaded
    bar.vocabulary = KeyboardVocabulary([
      LexiconEntry(userInput: "Donte", documentText: "Donte")
    ])
    proxy.before = "I dont"
    bar.typed(in: proxy, terms: [])
    #expect(bar.choices.contains("Donte"))
    #expect(bar.correction == "don’t")
  }
}
