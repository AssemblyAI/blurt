import Testing

@testable import BlurtiOSCore

@MainActor
@Suite("English typing context")
struct EnglishUsageTests {
  private let proxy = FakeProxy()
  private let bar = KeyboardSuggestions.withModels()

  @Test("Ranked words are available in the host app and back off to shorter contexts")
  func resource() {
    let usage = EnglishUsage.shared
    #expect(usage.frequency["the"] != nil)
    #expect(usage.candidates(after: "She wanted ").first == "to")
    #expect(usage.candidates(after: "We found ").contains("out"))
    #expect(usage.nextWords(after: "Thank ") == ["you", "me", "goodness"])
    #expect(usage.nextWords(after: "xzqq ").isEmpty)
    #expect(usage.candidates(after: "  ").isEmpty)
    #expect(usage.candidates(after: "Zelinde ").first == "is")
  }

  @Test("Only skip guesses for accepted words without a likely apostrophe")
  func apostropheChecks() {
    #expect(!KeyboardSuggestions.needsApostropheCheck("the", completions: ["the", "there"]))
    #expect(!KeyboardSuggestions.needsApostropheCheck("you're", completions: []))
    #expect(KeyboardSuggestions.needsApostropheCheck("one", completions: ["o’ne"]))
    #expect(KeyboardSuggestions.needsApostropheCheck("Zelinde", completions: []))
    for word in ["its", "cant", "im", "shed", "well", "ive", "were", "oclock"] {
      #expect(KeyboardSuggestions.needsApostropheCheck(word, completions: []))
    }
    for word in EnglishUsage.shared.frequency.keys where word.contains("'") {
      let literal = word.filter { $0 != "'" }
      #expect(KeyboardSuggestions.needsApostropheCheck(literal, completions: []))
    }
  }

  @Test("Keep valid words, possessives, initials, and unusual names intact")
  func validWords() {
    for word in ["fir", "teacher’s", "we'll", "their", "JP", "O’Neill", "y’all"] {
      bar.spellingOverride = { _ in ([], []) }
      proxy.before = "Ask " + word
      bar.typed(in: proxy, terms: [])
      #expect(bar.correction == nil)
    }
    bar.spellingOverride = { _ in (["Marina"], []) }
    proxy.before = "Invite Marika"
    bar.typed(in: proxy, terms: [])
    #expect(bar.correction == nil)
  }

  @Test("A distant possessive or literal guess cannot displace a stronger spelling")
  func nameEndings() {
    for (word, alternatives) in [
      ("Karis", ["Kris", "Paris", "Kari's"]), ("Giancarlos", ["Giancarlo's"]),
    ] {
      bar.spellingOverride = { text in (text == word ? [] : alternatives, []) }
      proxy.before = word
      bar.typed(in: proxy, terms: [])
      #expect(bar.correction == nil)
    }
    bar.spellingOverride = { _ in (["class", "clams", "clues", "Claes"], []) }
    proxy.before = "Join the claes"
    bar.typed(in: proxy, terms: [])
    #expect(bar.correction == "class")
  }

  @Test("An unusual name can be completed again in the same field")
  func repeatedName() {
    proxy.before = "Zelinde came by this morning. Please tell Zeli"
    bar.spellingOverride = { _ in ([], []) }
    bar.typed(in: proxy, terms: [])
    #expect(bar.choices.contains("Zelinde"))
    bar.reset()
    proxy.before = "Please tell Zeli"
    bar.typed(in: proxy, terms: [])
    #expect(!bar.choices.contains("Zelinde"))
  }

  @Test("Only the most recent matching word inside the context window can recur")
  func recentWindow() {
    bar.spellingOverride = { _ in ([], []) }
    proxy.before = "Zelinda met Zelinde today. Ask Zeli"
    bar.typed(in: proxy, terms: [])
    #expect(bar.choices == ["Zeli", "Zelinde"])
    proxy.before = "Zelinde " + String(repeating: "a ", count: 96) + "Zeli"
    bar.invalidateIfMoved(in: proxy)
    #expect(bar.choices.isEmpty)
    bar.typed(in: proxy, terms: [])
    #expect(bar.choices == ["Zeli"])
  }

  @Test("A missed space can be restored and the entire replacement undone")
  func missingSpace() {
    proxy.before = "They decidedto"
    bar.spellingOverride = { _ in (["decided"], []) }
    bar.typed(in: proxy, terms: [])
    #expect(bar.correction == "decided to")
    bar.correct(before: " ", in: proxy)
    proxy.insertText(" ")
    #expect(proxy.before == "They decided to ")
    proxy.backspace(with: bar)
    #expect(bar.choose("decidedto", in: proxy))
    #expect(proxy.before == "They decidedto")
  }

  @Test("Rank nearby edits, correcting a duplicate and a transposition together")
  func rankedEdits() {
    for (wrong, expected) in [("friensd", "friends"), ("gooign", "going"), ("stufied", "studied")] {
      var spelling = EnglishSpelling(wrong, after: "were ")
      let word = spelling.preferred(for: wrong, guesses: [], capitalized: false, fragment: false)
      #expect(word == expected)
    }
  }
}
