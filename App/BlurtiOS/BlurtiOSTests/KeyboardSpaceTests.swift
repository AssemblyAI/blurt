import Foundation
import Testing

@testable import BlurtiOSCore

@MainActor
@Suite("Accepting a suggestion with Space")
struct KeyboardSpaceTests {
  private let proxy = FakeProxy()
  private let bar = KeyboardSuggestions.withModels()

  private func type(_ text: String, guesses: [String], completions: [String], terms: [String] = []) {
    bar.reset()
    proxy.before = text
    bar.spellingOverride = { _ in (guesses, completions) }
    bar.typed(in: proxy, terms: terms)
  }

  @Test("Only the highlighted completion extends the word and Backspace offers the fragment")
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
      proxy.backspace(with: bar)
      #expect(bar.choose(String(input.split(separator: " ").last ?? ""), in: proxy))
      #expect(proxy.before == input)
    }
  }

  @Test("Literal words, weak guesses and short fragments stay as typed, and a close guess is taken")
  func keepFragment() {
    for (input, guesses, completions) in [
      ("My plan", [String](), ["planet", "planets"]),
      ("stay accu", ["ace"], ["accurate", "accusing", "accurately"]),
      ("I started writin", ["writing"], ["writing"]),
      ("the uni", ["un"], ["university"]),
      ("a compu", ["company"], ["computer science"]),
    ] {
      type(input, guesses: guesses, completions: completions)
      #expect(bar.correction == nil)
    }
    type("any diffe", guesses: ["diffs"], completions: ["different", "difference"])
    #expect(bar.correction == "diffs")
  }

  @Test("Tapping Keep, typing punctuation and editing existing text cannot trigger an extension")
  func keepOrEdit() {
    let typed = "On the keyb"
    type(typed, guesses: ["key"], completions: ["keyboard"])
    bar.correct(before: "!", in: proxy)
    #expect(proxy.before == typed)
    #expect(bar.choose("keyb", in: proxy))
    #expect(proxy.before == typed + " ")
    #expect(bar.restoration == nil)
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

  @Test("No contraction or capitalization is invented when UIKit has no candidates")
  func noCandidates() {
    for text in ["im", "cant", "its", "I think ill", "We were", "i", "wont", "thats"] {
      type(text, guesses: [], completions: [])
      #expect(bar.correction == nil)
      #expect(bar.choices == [String(text.split(separator: " ").last ?? "")])
      bar.correct(before: " ", in: proxy)
      #expect(proxy.before == text)
    }
  }

  @Test("The common prefix uses UIKit's order for a valid word and an apostrophe variant")
  func contractedVariants() {
    let word = "shed"
    #expect(KeyboardSuggestions.prefersContraction("she’d", over: word, options: ["she'd", "shed"], misspelled: false))
    #expect(
      !KeyboardSuggestions.prefersContraction("she'd", over: word, options: ["shed", "she'd"], misspelled: false))
    #expect(!KeyboardSuggestions.prefersContraction("she'd", over: word, options: [], misspelled: false))
  }

  @Test("A contextual query targets just the last word after Unicode text")
  func range() {
    let prefix = "🧑🏽‍💻 This sentence has more than twelve characters. "
    let query = KeyboardSuggestions.Query("we’l", after: prefix)
    #expect(query.text == prefix + "we'l")
    #expect(query.range == NSRange(location: prefix.utf16.count, length: 4))
    #expect(Range(query.range, in: query.text).map { query.text[$0] } == "we'l")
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

  @Test("Prefer the contextual transposition over an unrelated proper noun")
  func properNoun() {
    type("thsi", guesses: ["this", "Thai"], completions: [])
    #expect(bar.correction == "this")
    type("thsi", guesses: ["this", "Thai"], completions: ["thsis"])
    #expect(bar.correction == "this")
  }

  @Test("A sole spelling guess may move a repeated letter but never change the other letters")
  func misplacedDoubleLetter() {
    type("succeessful", guesses: ["successful"], completions: [])
    #expect(bar.correction == "successful")
    type("parralel", guesses: ["parallel"], completions: [])
    #expect(bar.correction == "parallel")
    #expect(!KeyboardSuggestions.movedDuplicate("monitor", to: "moniker"))
  }

  @Test("Keep the first suggestion but avoid redundant inflections in the last slot")
  func alternatives() {
    type("We play", guesses: [], completions: ["player", "players", "playground"])
    #expect(bar.choices == ["play", "player", "playground"])
    type("an educ", guesses: [], completions: ["educate", "educated", "education"])
    #expect(bar.choices == ["educ", "educate", "education"])
  }

  @Test("Dictionary fallback phrase endings follow the last two words and require a tap")
  func phrases() {
    bar.predictor = nil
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
