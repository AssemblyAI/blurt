import Testing
import UIKit

@testable import BlurtiOSCore

@MainActor
@Suite("Accepting a suggestion with Space")
struct KeyboardSpaceTests {
  private let proxy = FakeProxy()
  private let bar = KeyboardSuggestions()

  private func type(_ text: String, guesses: [String], completions: [String], terms: [String] = []) {
    bar.reset()
    proxy.before = text
    bar.spellingOverride = { _ in (guesses, completions) }
    bar.typed(in: proxy, terms: terms)
  }

  @Test("Only the highlighted completion extends the word and Backspace restores the fragment")
  func acceptAndUndo() {
    for (input, completions, expected) in [
      ("Meet us tomorr", ["tomorrow", "tomorrow's"], "tomorrow"),
      ("The proje", ["project", "projects"], "project"),
      ("Open the keyb", ["keyboard", "keyboards"], "keyboard"),
      ("Only Becau", ["because"], "Because"),
      ("please remem", ["remember", "remembering"], "remember"),
      ("very impor", ["important", "importantly"], "important"),
    ] {
      type(input, guesses: ["other"], completions: completions)
      #expect(bar.correction == expected)
      #expect(bar.choices.dropFirst().first == expected)
      bar.correct(before: " ", in: proxy)
      proxy.insertText(" ")
      #expect(proxy.before.hasSuffix(expected + " "))
      bar.typed(in: proxy, terms: [])
      #expect(bar.undo(in: proxy))
      #expect(proxy.before == input)
    }
  }

  @Test("Literal words, weak guesses, ambiguous stems and short fragments stay as typed")
  func keepFragment() {
    for (input, guesses, completions) in [
      ("My plan", [String](), ["planet", "planets"]),
      ("any diffe", ["diffs"], ["different", "difference"]),
      ("stay accu", ["ace"], ["accurate", "accusing", "accurately"]),
      ("I started writin", ["writing"], ["writing"]),
      ("the uni", ["un"], ["university"]),
      ("a compu", ["company"], ["computer science"]),
    ] {
      type(input, guesses: guesses, completions: completions)
      #expect(bar.correction == nil)
    }
  }

  @Test("Tapping Keep, typing punctuation and editing existing text cannot trigger an extension")
  func keepOrEdit() {
    let typed = "On the keyb"
    type(typed, guesses: ["key"], completions: ["keyboard"])
    bar.correct(before: "!", in: proxy)
    #expect(proxy.before == typed)
    #expect(bar.choose("keyb", in: proxy))
    #expect(proxy.before == typed + " ")
    #expect(!bar.undo(in: proxy))
    type(typed, guesses: ["key"], completions: ["keyboard"], terms: ["Keyb"])
    #expect(bar.correction == nil)
    proxy.after = " now"
    type(typed, guesses: ["key"], completions: ["keyboard"])
    #expect(bar.correction == nil)
    proxy.after = ""
    type(typed, guesses: ["key"], completions: ["keyboard"])
    proxy.before = "At the keyb"
    bar.correct(before: " ", in: proxy)
    #expect(proxy.before == "At the keyb")
  }

  @Test("Ambiguous contractions depend on the preceding clause")
  func clauses() {
    for (typed, expected) in [
      ("I think ill", "I’ll"), ("I know were", "we’re"), ("If its", "it’s"),
      ("Okay! Its", "It’s"), ("I feel ill", nil), ("They were", nil), ("It lost its", nil),
    ] {
      type(typed, guesses: [], completions: [])
      #expect(bar.correction == expected)
    }
    proxy.keyboardType = .asciiCapable
    type("I hope its", guesses: [], completions: [])
    #expect(bar.correction == "it's")
  }

  @Test("Adjacent keys, transpositions, hyphenations and duplicate letters")
  func closeErrors() {
    for (typed, guesses, completions, expected) in [
      ("hte", ["the"], [], "the"), ("gello", ["hello"], [], "hello"),
      ("helo", ["help"], ["helot"], "help"), ("comming", ["coming"], ["commingled"], "coming"),
      ("adress", ["a-dress", "address"], [], "address"), ("zello", ["hello"], [], nil),
      ("adress", ["a-dress", "abstract"], [], nil),
    ] {
      type(typed, guesses: guesses, completions: completions)
      #expect(bar.correction == expected)
    }
  }

  @Test("A title-case alternative needs an adjacent substitution and no competing continuation")
  func properNoun() {
    bar.spellingOverride = { word in
      word == "Thsi" ? (["This", "Thai"], []) : (["this", "tusi"], [])
    }
    proxy.before = "thsi"
    bar.typed(in: proxy, terms: [])
    #expect(bar.correction == "Thai")
    type("thsi", guesses: ["this", "Thai"], completions: ["thsis"])
    #expect(bar.correction == "this")
  }

  @Test("Keep the first suggestion but avoid redundant inflections in the last slot")
  func alternatives() {
    type("We play", guesses: [], completions: ["player", "players", "playground"])
    #expect(bar.choices == ["play", "player", "playground"])
    type("an educ", guesses: [], completions: ["educate", "educated", "education"])
    #expect(bar.choices == ["educ", "educate", "education"])
  }

  @Test("Common phrase endings follow the last two words and require a tap")
  func phrases() {
    for (sentence, word) in [
      ("Glad to ", "hear"), ("Long as ", "you"), ("We did not ", "want"), ("Back and ", "forth"),
      ("Invite friends and ", "family"), ("She didn't ", "have"),
    ] {
      type(sentence, guesses: [], completions: [])
      #expect(bar.choices.contains(word))
      #expect(bar.correction == nil)
      #expect(bar.choose(word, in: proxy))
      #expect(proxy.before == sentence + word + " ")
    }
  }
}
