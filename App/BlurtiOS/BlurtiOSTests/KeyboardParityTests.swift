import Testing
import UIKit

@testable import BlurtiOSCore

/// Verifies Apple keyboard typing and autocorrect parity scenarios through the suggestion bar.
@MainActor
@Suite("Apple keyboard typing parity")
struct KeyboardParityTests {
  @Test("Return triggers autocorrect, manual i-contractions capitalize, and suggestion taps handle trailing spaces")
  func appleTypingParity() throws {
    // Return triggers autocorrect on typos, contractions and pronoun "i".
    for (typed, expected) in [("dont", "don’t"), ("im", "I’m"), ("and i", "and I"), ("teh", "the")] {
      let (bar, proxy) = try KeyboardCorrectionTests.bar(after: typed)
      bar.correct(before: "\n", in: proxy)
      proxy.insertText("\n")
      #expect(proxy.before == expected + "\n")
    }

    // Manually typed curly-apostrophe "i’m"/"i’ll"/"i’ve"/"i’d" still capitalize "I".
    let manual = [
      ("and i’m", "and I’m"),
      ("and i’ll", "and I’ll"),
      ("and i’ve", "and I’ve"),
      ("and i’d", "and I’d"),
    ]
    for (typed, expected) in manual {
      let (bar, proxy) = try KeyboardCorrectionTests.bar(after: typed)
      bar.correct(before: " ", in: proxy)
      #expect(proxy.before == expected)
    }

    // Suggestion tap followed by redundant Space keeps a single space; ) and - remove it; \n keeps it.
    let (barSpace, proxySpace) = try KeyboardCorrectionTests.bar(after: "hel")
    #expect(barSpace.choose("hello", in: proxySpace))
    #expect(proxySpace.before == "hello ")
    #expect(barSpace.consumeSuggestionSpace(in: proxySpace))
    #expect(!barSpace.consumeSuggestionSpace(in: proxySpace))
    #expect(proxySpace.before == "hello ")

    for punct in [")", "-", ".", ",", "!", "?"] {
      let (barP, proxyP) = try KeyboardCorrectionTests.bar(after: "hel")
      #expect(barP.choose("hello", in: proxyP))
      barP.correct(before: punct, in: proxyP)
      proxyP.insertText(punct)
      #expect(proxyP.before == "hello" + punct)
    }

    let (barRet, proxyRet) = try KeyboardCorrectionTests.bar(after: "hel")
    #expect(barRet.choose("hello", in: proxyRet))
    barRet.correct(before: "\n", in: proxyRet)
    proxyRet.insertText("\n")
    #expect(proxyRet.before == "hello \n")
  }

  @Test(
    "Contractions, sentence-start lookback, and joined contractions match Apple",
    arguments: [
      ("were", "we’re"), ("its", "it’s"), ("ill", "I’ll"), ("hows", "how’s"),
      ("whys", "why’s"), ("itd", "it’d"), ("thatd", "that’d"), ("whod", "who’d"),
      ("howd", "how’d"), ("thered", "there’d"), ("maam", "ma’am"), ("shant", "shan’t"),
      ("well", "well"), ("Well done", "Well done"), ("I think well", "I think we’ll"),
      ("I think shed", "I think she’d"), ("In the shed", "In the shed"),
      ("It works well", "It works well"), ("Well see what happens", "We’ll see what happens"),
      ("dontknow", "don’t know"), ("whatsup", "what’s up"),
      ("alot", "a lot"), ("atleast", "at least"), ("seeyou", "see you"), ("i haveto go", "I have to go"),
    ])
  func contractionsAndLookback(keys: String, expected: String) throws {
    let got = try KeyboardCorrectionTests.typing(keys)
    #expect(got == expected, "\(keys) -> \(got)")
  }
}

extension KeyboardParityTests {
  @Test("A saved spelling is offered verbatim for a tap and left alone on Space")
  func savedCase() throws {
    let (bar, proxy) = try KeyboardCorrectionTests.bar(after: "Try blurt", terms: ["Blurt"])
    #expect(bar.correction == nil)
    #expect(bar.choices.prefix(2) == ["blurt", "Blurt"])
    #expect(bar.choose("Blurt", in: proxy))
    #expect(proxy.before == "Try Blurt ")
  }

  @Test("A name arriving after a suggestion was highlighted still prevents the edit")
  func lateName() throws {
    let (bar, proxy) = try KeyboardCorrectionTests.bar(after: "what are you doign")
    #expect(bar.correction == "doing")
    bar.vocabulary = KeyboardVocabulary([LexiconEntry(userInput: "Doign", documentText: "Doign")])
    bar.correct(before: " ", in: proxy)
    #expect(proxy.before == "what are you doign")
  }

  @Test("The next Space cannot rewrite a saved term or a word shortened with Backspace")
  func protectedLookBack() throws {
    let (saved, first) = try KeyboardCorrectionTests.bar(after: "it is to", terms: ["To"])
    let (edited, second) = try KeyboardCorrectionTests.bar(after: "it is top")
    second.backspace(with: edited)
    for (bar, proxy) in [(saved, first), (edited, second)] {
      bar.correct(before: " ", in: proxy)
      proxy.insertText(" late")
      bar.typed(in: proxy, terms: [])
      bar.correct(before: " ", in: proxy)
      #expect(proxy.before == "it is to late")
    }
  }

  @Test("A name or shortcut cannot be merged with the next word", arguments: [false, true])
  func protectedBoundary(late: Bool) async throws {
    for (value, expectedPrefix) in [("Beau", "beau "), ("Beautiful", "Beautiful ")] {
      let (bar, proxy) = try KeyboardCorrectionTests.bar(after: "")
      let lexicon = KeyboardVocabulary([LexiconEntry(userInput: "Beau", documentText: value)])
      if !late { bar.vocabulary = lexicon }
      proxy.insertText("beau")
      bar.typed(in: proxy, terms: [], background: true)
      bar.correct(before: " ", in: proxy)
      proxy.insertText(" tiful")
      bar.typed(in: proxy, terms: [], background: true)
      await bar.pending?.value
      if late {
        bar.vocabulary = lexicon
        await bar.pending?.value
      }
      #expect(bar.original == "tiful")
      bar.correct(before: " ", in: proxy)
      let want = late ? "beau " : expectedPrefix
      #expect(proxy.before.hasPrefix(want))
    }
  }

  @Test("Caps Lock offers uppercase completions, including after just the first letter")
  func capsLockCompletions() throws {
    for prefix in ["H", "HEL"] {
      let (bar, proxy) = try KeyboardCorrectionTests.bar(after: prefix)
      let choices = bar.choices(capsLocked: true)
      #expect(choices.first == prefix)
      let completion = try #require(choices.dropFirst().first)
      #expect(completion == completion.uppercased())
      if prefix == "HEL" { #expect(completion == "HELLO") }
      #expect(bar.choose(completion, in: proxy, capsLocked: true))
      #expect(proxy.before == completion + " ")
    }
  }

  @Test("Capitalized acronyms stay literal and mixed-case identifiers stay out of predictions")
  func literalUppercase() throws {
    for text in ["TEH", "DONT", "NASA"] {
      let (bar, proxy) = try KeyboardCorrectionTests.bar(after: text)
      #expect(bar.correction == nil)
      bar.correct(before: " ", in: proxy)
      #expect(proxy.before == text)
    }
    #expect(try KeyboardCorrectionTests.bar(after: "BlurtEngine").0.choices.isEmpty)
  }

  @Test("Apostrophe joins a tapped completion, but a new quote keeps the space")
  func suggestionApostrophe() throws {
    for (key, expected) in [("'", "hello’"), ("\"", "hello “")] {
      let (bar, proxy) = try KeyboardCorrectionTests.bar(after: "hel")
      #expect(bar.choose("hello", in: proxy))
      bar.correct(before: key, in: proxy)
      proxy.insertText(SmartQuotes.typed(key, in: proxy))
      #expect(proxy.before == expected)
    }
  }

  @Test("An opening single quote or em dash starts a new word", arguments: ["Hi ‘", "Hi—", "Hi '", "Hi {", "self-"])
  func startsWord(prefix: String) throws {
    let (bar, proxy) = try KeyboardCorrectionTests.bar(after: prefix + "dont")
    #expect(bar.original == "dont")
    bar.correct(before: " ", in: proxy)
    #expect(proxy.before == prefix + "don’t")
  }

  @Test("Closing brackets, quotes, and hyphens trigger autocorrect and support Backspace restore")
  func closingDelimitersAutocorrect() throws {
    for (typed, sep, expected) in [
      ("teh", ")", "the)"),
      ("teh", "]", "the]"),
      ("teh", "}", "the}"),
      ("teh", "-", "the-"),
      ("dont", "”", "don’t”"),
      ("teh", "\"", "the\""),
    ] {
      let (bar, proxy) = try KeyboardCorrectionTests.bar(after: typed)
      bar.correct(before: sep, in: proxy)
      proxy.insertText(sep)
      #expect(proxy.before == expected)
      proxy.backspace(with: bar)
      #expect(bar.restoration == typed)
      #expect(bar.choose(typed, in: proxy))
      #expect(proxy.before == typed)
    }
  }
  @Test("The model finishing its load completes a prefix already typed")
  func firstWord() async throws {
    let (loaded, proxy) = try KeyboardCorrectionTests.bar(after: "hel")
    let bar = KeyboardSuggestions()
    let predictor = try #require(loaded.predictor)
    bar.loadPredictor = { predictor }
    bar.prepare(store: nil)
    bar.typed(in: proxy, terms: [])
    #expect(bar.choices == ["hel"])
    #expect(await until { bar.choices.contains("hello") })
  }

  @Test(
    "Canonical days, months, brands, accents, contractions, and possessives match stock iOS",
    arguments: [
      ("monday", "Monday"), ("friday", "Friday"), ("january", "January"), ("december", "December"),
      ("christmas", "Christmas"), ("halloween", "Halloween"), ("thanksgiving", "Thanksgiving"),
      ("iphone", "iPhone"), ("Iphone", "iPhone"), ("IPHONE", "IPHONE"), ("ipad", "iPad"),
      ("ios", "iOS"), ("macos", "macOS"), ("youtube", "YouTube"), ("github", "GitHub"),
      ("fiance", "fiancé"), ("Fiance", "Fiancé"), ("fiancee", "fiancée"), ("jalapeno", "jalapeño"),
      ("saute", "sauté"), ("pinata", "piñata"), ("cafe", "cafe"), ("naive", "naive"),
      ("whatre", "what’re"), ("howre", "how’re"), ("wherere", "where’re"), ("whenre", "when’re"),
      ("whyre", "why’re"), ("whyd", "why’d"), ("whenll", "when’ll"), ("wherell", "where’ll"),
      ("howll", "how’ll"), ("todays", "today’s"), ("everyones", "everyone’s"), ("someones", "someone’s"),
      ("anyones", "anyone’s"), ("nobodys", "nobody’s"), ("everybodys", "everybody’s"),
      ("somebodys", "somebody’s"), ("anybodys", "anybody’s"),
      ("english", "English"), ("california", "California"), ("facetime", "FaceTime"),
      ("airpods", "AirPods"), ("mcdonalds", "McDonald’s"), ("wifi", "WiFi"), ("usa", "USA"),
      ("touche", "touché"), ("souffle", "soufflé"), ("acai", "açaí"),
    ])
  func canonicalSpellings(typed: String, expected: String) throws {
    let (bar, proxy) = try KeyboardCorrectionTests.bar(after: typed)
    bar.correct(before: " ", in: proxy)
    #expect(proxy.before == expected)
  }

  @Test("Slash commits the preceding typo without autocorrecting paths after it")
  func slashSeparator() throws {
    let (before, proxyBefore) = try KeyboardCorrectionTests.bar(after: "adn")
    before.correct(before: "/", in: proxyBefore)
    proxyBefore.insertText("/")
    #expect(proxyBefore.before == "and/")

    let (after, proxyAfter) = try KeyboardCorrectionTests.bar(after: "and/teh")
    after.correct(before: " ", in: proxyAfter)
    #expect(proxyAfter.before == "and/teh")
  }

  @Test("Keeping or undoing a correction suppresses repeat rewrites in the same session")
  func sessionRejectionMemory() throws {
    // Keeping via quoted left slot
    let (quoted, proxyA) = try KeyboardCorrectionTests.bar(after: "doign")
    #expect(quoted.correction == "doing")
    #expect(quoted.choose("doign", in: proxyA))
    proxyA.insertText("doign")
    quoted.typed(in: proxyA, terms: [])
    #expect(quoted.correction == nil)
    quoted.correct(before: " ", in: proxyA)
    #expect(proxyA.before == "doign doign")

    // Undoing via Backspace restoration
    let (undone, proxyB) = try KeyboardCorrectionTests.bar(after: "doign")
    undone.correct(before: " ", in: proxyB)
    proxyB.insertText(" ")
    undone.typed(in: proxyB, terms: [])
    proxyB.backspace(with: undone)
    #expect(undone.choose("doign", in: proxyB))
    proxyB.insertText(" doign")
    undone.typed(in: proxyB, terms: [])
    #expect(undone.correction == nil)
    undone.correct(before: " ", in: proxyB)
    #expect(proxyB.before == "doign doign")

    // Resetting clears the transient session memory
    undone.reset()
    proxyB.before = "doign"
    undone.typed(in: proxyB, terms: [])
    #expect(undone.correction == "doing")
  }

  @Test("Text replacement shortcuts auto-expand on Space and punctuation, even before the model loads")
  func textReplacementExpansion() throws {
    let entries = [
      LexiconEntry(userInput: "omw", documentText: "On my way!"),
      LexiconEntry(userInput: "sig", documentText: "Best,\nAlex"),
    ]
    // Works before Core ML finishes loading (predictor == nil)
    let cold = KeyboardSuggestions()
    cold.applyLexicon(entries)
    let coldProxy = FakeProxy()
    coldProxy.autocapitalizationType = .none
    coldProxy.before = "omw"
    cold.typed(in: coldProxy, terms: [])
    #expect(cold.correction == "On my way!")
    cold.correct(before: " ", in: coldProxy)
    #expect(coldProxy.before == "On my way!")

    // Works with punctuation and multi-line expansions on the loaded model
    let (bar, proxy) = try KeyboardCorrectionTests.bar(after: "")
    bar.applyLexicon(entries)
    proxy.before = "omw"
    bar.typed(in: proxy, terms: [])
    bar.correct(before: ".", in: proxy)
    proxy.insertText(".")
    #expect(proxy.before == "On my way!.")

    proxy.before = "sig"
    bar.typed(in: proxy, terms: [])
    bar.correct(before: " ", in: proxy)
    #expect(proxy.before == "Best,\nAlex")
  }

  @Test("Unlisted contact names auto-capitalize while dictionary-word contacts stay lowercase")
  func contactNameCapitalization() throws {
    let (bar, proxy) = try KeyboardCorrectionTests.bar(after: "")
    bar.applyLexicon([
      LexiconEntry(userInput: "Kroman", documentText: "Kroman"),
      LexiconEntry(userInput: "Grace", documentText: "Grace"),
    ])
    proxy.before = "kroman"
    bar.typed(in: proxy, terms: [])
    #expect(bar.correction == "Kroman")
    bar.correct(before: " ", in: proxy)
    #expect(proxy.before == "Kroman")

    // Common dictionary word contact must not auto-capitalize mid-sentence
    proxy.before = "grace"
    bar.typed(in: proxy, terms: [])
    #expect(bar.correction == nil)
    bar.correct(before: " ", in: proxy)
    #expect(proxy.before == "grace")

    // Straight-quotes field keeps straight apostrophe on mixed-case canonical spellings
    proxy.smartQuotesType = .no
    proxy.before = "mcdonalds"
    bar.typed(in: proxy, terms: [])
    bar.correct(before: " ", in: proxy)
    #expect(proxy.before == "McDonald's")
  }
}
