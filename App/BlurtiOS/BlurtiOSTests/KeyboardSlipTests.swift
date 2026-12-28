import Foundation
import Testing

@testable import BlurtiOSCore

/// Slips that cross a word's edge: a Space missed beside a typo, Shift held too long
/// and another mark struck for an apostrophe.
@MainActor
@Suite("Slips across a word's edge")
struct KeyboardSlipTests {
  /// Types as the keyboard does, where a punctuation mark also finishes the word before it.
  private func typing(_ keys: String) throws -> String {
    let (bar, proxy) = try KeyboardCorrectionTests.bar(after: "")
    for key in keys + " " {
      if !key.isLetter { bar.correct(before: String(key), in: proxy) }
      proxy.insertText(String(key))
      bar.typed(in: proxy, terms: [])
    }
    return proxy.before.trimmingCharacters(in: .whitespaces)
  }

  @Test(
    "Two words run together with a slip in one come apart",
    arguments: [
      ("see youlatwr", "see you later"),
      ("goodmornign everyone", "good morning everyone"),
      ("lookingforwrd to it", "looking forward to it"),
    ])
  func missedSpaceBesideASlip(keys: String, expected: String) throws {
    #expect(try typing(keys) == expected)
  }

  @Test(
    "An unfamiliar word is not taken for two",
    arguments: ["deploy it on kubernetes", "we use langchain for that", "open the dockerfile"])
  func keepsUnfamiliarWords(keys: String) throws {
    #expect(try typing(keys) == keys)
  }

  @Test(
    "Shift held a letter too long is lowered", arguments: [("THe plan", "The plan"), ("HEllo there", "Hello there")])
  func lowersHeldShift(keys: String, expected: String) throws {
    #expect(try typing(keys) == expected)
  }

  @Test("Two capitals that belong are not a held Shift")
  func tellsHeldShift() {
    for word in ["THe", "HEllo", "WAs", "HIs"] { #expect(KeyboardSuggestions.heldShift(word)) }
    for word in ["TVs", "PCs", "IDs", "PhD", "IPhone", "NASA", "OK", "The", "iPhone"] {
      #expect(!KeyboardSuggestions.heldShift(word))
    }
  }

  @Test(
    "A mark beside the apostrophe is read as one inside a contraction",
    arguments: [("i don;t know", "I don’t know"), ("i;m here", "I’m here"), ("they wouldn;t go", "they wouldn’t go")])
  func mendsTheMark(keys: String, expected: String) throws {
    #expect(try typing(keys) == expected)
  }

  @Test("Other text around those marks is left alone")
  func tellsMismarked() {
    #expect(KeyboardSuggestions.mismarked(endOf: "i don;t") == "don;t")
    #expect(KeyboardSuggestions.mismarked(endOf: "say \"hello") == nil)
    #expect(KeyboardSuggestions.mismarked(endOf: "wait;then") == nil)
    #expect(KeyboardSuggestions.mismarked(endOf: "don;") == nil)
    #expect(KeyboardSuggestions.awaitsMark("wouldn", before: ";"))
    #expect(!KeyboardSuggestions.awaitsMark("wouldn", before: " "))
    #expect(!KeyboardSuggestions.awaitsMark("i", before: ";"))
  }

  @Test("Shorthand is never a typo", arguments: ["thx for that", "omg idk tbh", "run npm install"])
  func keepsShorthand(keys: String) throws {
    #expect(try typing(keys) == keys)
  }
}
