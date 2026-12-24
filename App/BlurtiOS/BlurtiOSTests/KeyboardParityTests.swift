import Testing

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
