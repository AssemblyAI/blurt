import Testing
import UIKit

@testable import BlurtiOSCore

/// Verifies single-word proper nouns, possessives, multi-word proper-noun phrases,
/// ambiguous lowercase protections, and immediate Backspace undo after `.` / Return.
@MainActor
@Suite("Proper nouns and punctuation Backspace parity")
struct KeyboardProperNounTests {
  @Test(
    "Single-word proper nouns across names, places, religions, holidays, and brands capitalize on Space",
    arguments: [
      ("alex", "Alex"), ("sarah", "Sarah"), ("michael", "Michael"), ("david", "David"),
      ("emily", "Emily"), ("jennifer", "Jennifer"), ("daniel", "Daniel"), ("rachel", "Rachel"),
      ("carlos", "Carlos"), ("august", "August"), ("austin", "Austin"),
      ("france", "France"), ("germany", "Germany"), ("italy", "Italy"), ("spain", "Spain"),
      ("japan", "Japan"), ("india", "India"), ("brazil", "Brazil"), ("ireland", "Ireland"),
      ("england", "England"), ("ukraine", "Ukraine"),
      ("alaska", "Alaska"), ("arizona", "Arizona"), ("colorado", "Colorado"), ("hawaii", "Hawaii"),
      ("illinois", "Illinois"), ("michigan", "Michigan"), ("ohio", "Ohio"), ("oregon", "Oregon"),
      ("virginia", "Virginia"), ("washington", "Washington"),
      ("atlanta", "Atlanta"), ("dallas", "Dallas"), ("houston", "Houston"), ("denver", "Denver"),
      ("midwest", "Midwest"), ("mideast", "Mideast"),
      ("toronto", "Toronto"), ("sydney", "Sydney"), ("berlin", "Berlin"), ("rome", "Rome"),
      ("berkeley", "Berkeley"), ("harvard", "Harvard"), ("stanford", "Stanford"),
      ("russian", "Russian"), ("arabic", "Arabic"), ("portuguese", "Portuguese"),
      ("christian", "Christian"), ("jewish", "Jewish"), ("muslim", "Muslim"),
      ("easter", "Easter"), ("thanksgiving", "Thanksgiving"), ("hanukkah", "Hanukkah"),
      ("ramadan", "Ramadan"),
      ("google", "Google"), ("chatgpt", "ChatGPT"), ("instagram", "Instagram"), ("airbnb", "Airbnb"),
      ("samsung", "Samsung"), ("linux", "Linux"), ("siri", "Siri"), ("gmail", "Gmail"),
      ("wikipedia", "Wikipedia"), ("wendys", "Wendy’s"), ("lowes", "Lowe’s"),
    ])
  func singleWordProperNouns(typed: String, expected: String) throws {
    #expect(try KeyboardCorrectionTests.typing(typed) == expected)
  }

  @Test(
    "Ambiguous common words and acronyms stay lowercase",
    arguments: [
      "apple", "cologne", "potter", "may", "march", "will", "mark", "bill", "grace", "china", "turkey", "polish",
      "midwestern", "united", "frank", "max", "bible", "pacific",
      "slack", "twitter", "uber", "windows", "android", "discord", "chrome", "excel", "zoom",
      "notion", "outlook", "safari", "subway", "visa", "uk", "nyc", "nasa", "fbi", "api",
    ])
  func ambiguousWordsStayLowercase(word: String) throws {
    let (bar, proxy) = try KeyboardCorrectionTests.bar(after: word)
    #expect(bar.correction == nil)
    bar.correct(before: " ", in: proxy)
    #expect(proxy.before == word)
  }

  @Test(
    "Possessives of proper nouns inherit capitalization automatically",
    arguments: [
      ("alexs", "Alex’s"), ("sarahs", "Sarah’s"), ("johns", "John’s"),
      ("google's", "Google’s"), ("iphone's", "iPhone’s"), ("california's", "California’s"),
    ])
  func properNounPossessives(typed: String, expected: String) throws {
    #expect(try KeyboardCorrectionTests.typing(typed) == expected)
  }

  @Test(
    "Two-word proper-noun phrases capitalize both words retroactively on Space",
    arguments: [
      ("new york", "New York"),
      ("los angeles", "Los Angeles"),
      ("san francisco", "San Francisco"),
      ("san diego", "San Diego"),
      ("las vegas", "Las Vegas"),
      ("new jersey", "New Jersey"),
      ("new mexico", "New Mexico"),
      ("new england", "New England"),
      ("north carolina", "North Carolina"),
      ("rhode island", "Rhode Island"),
      ("united states", "United States"),
      ("united kingdom", "United Kingdom"),
      ("hong kong", "Hong Kong"),
      ("costa rica", "Costa Rica"),
      ("puerto rico", "Puerto Rico"),
      ("south korea", "South Korea"),
      ("new zealand", "New Zealand"),
      ("south africa", "South Africa"),
      ("silicon valley", "Silicon Valley"),
      ("wall street", "Wall Street"),
      ("white house", "White House"),
      ("central park", "Central Park"),
      ("times square", "Times Square"),
      ("star wars", "Star Wars"),
      ("harry potter", "Harry Potter"),
      ("tim cook", "Tim Cook"),
      ("steve jobs", "Steve Jobs"),
      ("elon musk", "Elon Musk"),
      ("taylor swift", "Taylor Swift"),
      ("trader joes", "Trader Joe’s"),
      ("new yrok", "New York"),
    ])
  func multiWordProperNouns(typed: String, expected: String) throws {
    let got = try KeyboardCorrectionTests.typing(typed)
    #expect(got == expected, "\(typed) -> \(got)")
  }

  @Test("Multi-word proper nouns respect straight quotes, ALL CAPS, existing casing, and undo rejection")
  func multiWordEdgeCases() throws {
    // Already properly capitalized phrase does not offer a redundant correction
    let (already, proxyAlready) = try KeyboardCorrectionTests.bar(after: "New")
    already.correct(before: " ", in: proxyAlready)
    proxyAlready.insertText(" York")
    already.typed(in: proxyAlready, terms: [])
    #expect(already.correction == nil)

    // Straight quotes and allCharacters formatting
    let (straight, proxyStraight) = try KeyboardCorrectionTests.bar(after: "")
    proxyStraight.smartQuotesType = .no
    proxyStraight.before = "trader"
    straight.typed(in: proxyStraight, terms: [])
    straight.correct(before: " ", in: proxyStraight)
    proxyStraight.insertText(" joes")
    straight.typed(in: proxyStraight, terms: [])
    #expect(straight.correction == "Trader Joe's")

    let (caps, proxyCaps) = try KeyboardCorrectionTests.bar(after: "")
    proxyCaps.autocapitalizationType = .allCharacters
    proxyCaps.before = "new"
    caps.typed(in: proxyCaps, terms: [])
    caps.correct(before: " ", in: proxyCaps)
    proxyCaps.insertText(" york")
    caps.typed(in: proxyCaps, terms: [])
    #expect(caps.correction == "NEW YORK")

    // ALL CAPS first word stays literal and does not trigger phrase capitalization
    let (allCaps, proxyAllCaps) = try KeyboardCorrectionTests.bar(after: "NEW")
    allCaps.correct(before: " ", in: proxyAllCaps)
    proxyAllCaps.insertText(" jersey")
    allCaps.typed(in: proxyAllCaps, terms: [])
    #expect(allCaps.correction == nil)

    // Backspace undo remembers rejection for the phrase in the current session
    let (bar, proxy) = try KeyboardCorrectionTests.bar(after: "new")
    bar.correct(before: " ", in: proxy)
    proxy.insertText(" york")
    bar.typed(in: proxy, terms: [])
    bar.correct(before: " ", in: proxy)
    proxy.insertText(" ")
    bar.typed(in: proxy, terms: [])
    #expect(proxy.before == "New York ")
    proxy.backspace(with: bar)
    #expect(bar.restoration == "new york")
    #expect(bar.choose("new york", in: proxy))
    #expect(proxy.before == "new york")
    proxy.insertText(" new")
    bar.typed(in: proxy, terms: [])
    bar.correct(before: " ", in: proxy)
    proxy.insertText(" york")
    bar.typed(in: proxy, terms: [])
    #expect(bar.correction == nil)
  }

  @Test("Backspace immediately after period or Return autocorrect reverts to the original spelling")
  func immediateBackspaceAfterPeriodOrReturn() throws {
    for separator in [".", "\n"] {
      let (bar, proxy) = try KeyboardCorrectionTests.bar(after: "teh")
      bar.correct(before: separator, in: proxy)
      proxy.insertText(separator)
      bar.typed(in: proxy, terms: [])
      #expect(proxy.before == "the" + separator)

      // Single Backspace removes the separator AND reverts "the" -> "teh"
      proxy.backspace(with: bar)
      #expect(proxy.before == "teh")
      #expect(bar.restoration == nil)

      // Re-typing the separator respects the rejection and leaves "teh" alone
      bar.correct(before: separator, in: proxy)
      proxy.insertText(separator)
      #expect(proxy.before == "teh" + separator)
    }
  }

  @Test("Proper nouns and multi-word places still capitalize when those words also appear in Contacts")
  func properNounsOverlapContacts() throws {
    let entries = [
      LexiconEntry(userInput: "Atlanta", documentText: "Atlanta"),
      LexiconEntry(userInput: "San", documentText: "San"),
      LexiconEntry(userInput: "Francisco", documentText: "Francisco"),
      LexiconEntry(userInput: "David", documentText: "David"),
    ]
    let (bar, proxy) = try KeyboardCorrectionTests.bar(after: "")
    bar.applyLexicon(entries)

    for (typed, expected) in [("atlanta", "Atlanta"), ("david", "David")] {
      proxy.before = typed
      bar.typed(in: proxy, terms: [])
      #expect(bar.correction == expected)
      bar.correct(before: " ", in: proxy)
      #expect(proxy.before == expected)
      bar.reset()
    }

    proxy.before = "san"
    bar.typed(in: proxy, terms: [])
    bar.correct(before: " ", in: proxy)
    proxy.insertText(" francisco")
    bar.typed(in: proxy, terms: [])
    #expect(bar.correction == "San Francisco")
    bar.correct(before: " ", in: proxy)
    #expect(proxy.before == "San Francisco")
  }

  @Test("KeyboardProperNouns parses single-word, tab-mapped, and multi-word truecase lines")
  func properNounsTableParser() {
    let table = KeyboardProperNouns(
      contents: """
        Berkeley
        fiance\tfiancé
        New York
        trader joes\tTrader Joe's

        """
    )
    #expect(table.canonical(for: "berkeley") == "Berkeley")
    #expect(table.canonical(for: "berkeley's") == "Berkeley's")
    #expect(table.canonical(for: "fiance") == "fiancé")
    #expect(table.canonical(for: "unknown") == nil)
    #expect(table.phrase(first: "new", second: "york") == "New York")
    #expect(table.phrase(first: "trader", second: "joes") == "Trader Joe's")
    #expect(table.phraseStarts == ["new", "trader"])
    #expect(KeyboardProperNouns.empty.canonical(for: "berkeley") == nil)
    #expect(KeyboardProperNouns.empty.phraseStarts.isEmpty)
  }
}
