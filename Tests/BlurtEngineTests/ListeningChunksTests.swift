import Testing

@testable import BlurtEngine

@Suite("ListeningChunks")
struct ListeningChunksTests {
  /// One `segments(of:)` expectation at the first piece’s length cap.
  struct Case: Sendable, CustomTestStringConvertible {
    let name: String
    let text: String
    let expected: [String]
    var testDescription: String { name }
  }

  static let cases: [Case] = [
    Case(
      name: "cuts at sentence ends, keeping the punctuation",
      text: "It works. Does it? Yes it does!",
      expected: ["It works.", "Does it?", "Yes it does!"]
    ),
    Case(
      name: "a closing curly quote still ends the sentence",
      text: "She said “you uploaded me.” The clock ticks.",
      expected: ["She said “you uploaded me.”", "The clock ticks."]
    ),
    Case(
      name: "a sentence ending inside guillemets stays together",
      text: "Elle répond «oui.» Nous terminerons demain.",
      expected: ["Elle répond «oui.»", "Nous terminerons demain."]
    ),
    Case(
      name: "decimals and versions are not sentence ends",
      text: "Pi is 3.14 in v1.2 today.",
      expected: ["Pi is 3.14 in v1.2 today."]
    ),
    Case(
      name: "one-word sentences join the next — abbreviations don't flush alone",
      text: "Dr. Smith is in. Go.",
      expected: ["Dr. Smith is in. Go."]
    ),
    Case(
      name: "a short trailing sentence joins the previous one",
      text: "That went well. Thanks.",
      expected: ["That went well. Thanks."]
    ),
    Case(name: "a lone short sentence is its own segment", text: "Hi.", expected: ["Hi."]),
    Case(
      name: "line breaks end a segment even without punctuation",
      text: "Release notes here\n\nFixed the paste bug",
      expected: ["Release notes here", "Fixed the paste bug"]
    ),
    Case(
      name: "a Windows line break (one \\r\\n Character) ends a segment too",
      text: "Heading one\r\nThis is the body. And more here\rLast line",
      expected: ["Heading one", "This is the body.", "And more here", "Last line"]
    ),
    Case(name: "blank input yields nothing to send", text: "  \n ", expected: []),
  ]

  @Test("segments cuts text into speakable sentences", arguments: cases)
  func segments(_ c: Case) {
    #expect(ListeningChunks.segments(of: c.text, maxCharacters: ListeningChunks.firstMaxCharacters) == c.expected)
  }

  @Test("a runaway sentence splits at whitespace under the cap")
  func runaway() {
    let pieces = ListeningChunks.segments(of: "alpha beta gamma delta epsilon", maxCharacters: 12)
    #expect(pieces == ["alpha beta", "gamma delta", "epsilon"])
    #expect(pieces.allSatisfy { $0.count <= 12 })
  }

  @Test("a run with no whitespace is cut hard at the cap")
  func hardCut() {
    #expect(ListeningChunks.segments(of: "abcdefghij", maxCharacters: 4) == ["abcd", "efgh", "ij"])
  }

  @Test("a cap under 1 is read as 1 rather than looping forever")
  func nonPositiveCap() {
    #expect(ListeningChunks.segments(of: "ab cd", maxCharacters: 0) == ["a", "b", "c", "d"])
    #expect(ListeningChunks.segments(of: "Hi there.", maxCharacters: -5).joined() == "Hithere.")
  }

  @Test("packing later requests preserves hard cuts within a word")
  func unbrokenSelection() {
    let text = String(repeating: "abcdef", count: 300)
    let pieces = ListeningChunks.chunks(of: text)
    #expect(pieces.map(\.count) == [400, 1_400])
    #expect(pieces.joined() == text)
  }
}

extension ListeningChunks {
  /// The text of each piece, for the tests that only check where the cuts fall.
  static func segments(of text: String, maxCharacters: Int) -> [String] {
    pieces(of: text, maxCharacters: maxCharacters).map(\.text)
  }
}
