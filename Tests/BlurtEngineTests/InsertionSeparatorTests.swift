import Testing

@testable import BlurtEngine

@Suite("InsertionSeparator.withLeadingSeparator")
struct InsertionSeparatorTests {
  /// One `withLeadingSeparator(_:after:)` expectation: the text being inserted,
  /// the text already before the caret, and what actually gets inserted.
  struct Case: Sendable, CustomTestStringConvertible {
    let name: String
    let text: String
    let prior: String?
    let expected: String
    var testDescription: String { name }
  }

  static let cases: [Case] = [
    Case(
      name: "prepends a space when prior text doesn't end in whitespace",
      text: "Second.",
      prior: "First.",
      expected: " Second."
    ),
    Case(
      name: "no separator when prior text already ends in a space",
      text: "Second.",
      prior: "First. ",
      expected: "Second."
    ),
    Case(
      name: "no separator when prior text ends in a newline",
      text: "Second.",
      prior: "First.\n",
      expected: "Second."
    ),
    Case(
      name: "no separator before a dictated period: it closes the prior sentence",
      text: ".",
      prior: "say hello",
      expected: "."
    ),
    Case(
      name: "no separator before a comma-led continuation",
      text: ", then",
      prior: "well",
      expected: ", then"
    ),
    Case(
      name: "no separator before a closing bracket",
      text: ")",
      prior: "Call me (maybe",
      expected: ")"
    ),
    Case(
      name: "no separator before a percent sign",
      text: "%",
      prior: "100",
      expected: "%"
    ),
    Case(
      name: "a word-led paste still takes the space",
      text: "(aside)",
      prior: "hello",
      expected: " (aside)"
    ),
    Case(
      name: "no leading space into an empty field (nil prior text)",
      text: "Second.",
      prior: nil,
      expected: "Second."
    ),
    Case(name: "no leading space when prior text is empty", text: "Second.", prior: "", expected: "Second."),
    Case(
      name: "doesn't double up when the new text already starts with whitespace",
      text: " Second.",
      prior: "First.",
      expected: " Second."
    ),
    Case(name: "returns empty text unchanged", text: "", prior: "First.", expected: ""),
    // The rules key on Character.isWhitespace: a trailing tab, carriage return,
    // or non-breaking space suppresses the separator like a plain space does…
    Case(name: "a trailing tab counts as whitespace", text: "Second.", prior: "First.\t", expected: "Second."),
    Case(
      name: "a trailing carriage return counts as whitespace",
      text: "Second.",
      prior: "First.\r",
      expected: "Second."
    ),
    Case(
      name: "a trailing non-breaking space counts as whitespace",
      text: "Second.",
      prior: "First.\u{00A0}",
      expected: "Second."
    ),
    // …and text already leading with a tab or non-breaking space isn't doubled.
    Case(
      name: "text leading with a tab isn't doubled",
      text: "\tSecond.",
      prior: "First.",
      expected: "\tSecond."
    ),
    Case(
      name: "text leading with a non-breaking space isn't doubled",
      text: "\u{00A0}Second.",
      prior: "First.",
      expected: "\u{00A0}Second."
    ),
  ]

  @Test(
    "Dictation fits between existing words and leaves the host's punctuation in place",
    arguments: [
      ("I ", "really.", "like this.", "I really like this."),
      ("I ", "really do.", "  like this.", "I really do  like this."),
      ("We ", "can.", "\u{00A0}meet.", "We can\u{00A0}meet."),
      ("I ", "can.", " \nwait", "I can. \nwait"),
      ("We ", "met.", "  ", "We met.  "),
      ("Ask ", "J.", " about it.", "Ask J. about it."),
      ("I ", "really!", " mean it.", "I really mean it."),
      ("I ", "really!!", " mean it.", "I really!! mean it."),
      ("I", "really?", " like this.", "I really like this."),
      ("I", "really", "like this.", "I really like this."),
      ("Please bring (", "fresh fruit.", ") to lunch.", "Please bring (fresh fruit) to lunch."),
      ("I met ", "Sarah.", " yesterday.", "I met Sarah yesterday."),
      ("She works at ", "NASA.", ".", "She works at NASA."),
      ("The ", "NASA.", "team", "The NASA team"),
      ("We can meet ", "tomorrow?", ", if possible.", "We can meet tomorrow, if possible."),
      ("We can meet ", "tomorrow", ", then eat", "We can meet tomorrow, then eat"),
      ("She asked (", "Really?", ")", "She asked (Really?)"),
      ("Well ", "maybe...", ", he said.", "Well maybe..., he said."),
      ("Are you coming ", "tomorrow.", "?", "Are you coming tomorrow?"),
      ("I ", "think you will.", "like this.", "I think you will like this."),
      ("We can meet ", "tomorrow.", ".", "We can meet tomorrow."),
      ("We can meet", "tomorrow.", ", then eat", "We can meet tomorrow, then eat"),
      ("Wait", "what?", "?", "Wait what?"),
      ("Hi", ".", ".", "Hi."),
      ("I ", "really ", "like this.", "I really like this."),
      ("He said ", "go.", " Next.", "He said go. Next."),
      ("Hello", "there.", "\nnext", "Hello there.\nnext"),
      ("The ", "U.S.", "team", "The U.S. team"),
      ("I ", "think...", "maybe", "I think... maybe"),
      ("你好", "世界。", "。", "你好世界。"),
      ("我", "很", "喜欢", "我很喜欢"),
    ])
  func fitting(prior: String, text: String, following: String, expected: String) {
    let insertion = InsertionSeparator.forInsertion(text, after: prior, before: following)
    #expect(prior + insertion + following == expected)
  }

  @Test("No following context leaves the transcript ending unchanged")
  func unknownSuffix() {
    #expect(InsertionSeparator.forInsertion("tomorrow.", after: "until", before: nil) == " tomorrow.")
    #expect(InsertionSeparator.forInsertion("", after: "until", before: "more").isEmpty)
  }

  @Test("the separator depends on the prior text's end and the new text's start", arguments: cases)
  func separator(_ c: Case) {
    #expect(InsertionSeparator.withLeadingSeparator(c.text, after: c.prior) == c.expected)
  }

  @Test(
    "no separator after an opener (bracket, opening quote, @, $)",
    arguments: [
      "Call me (",
      "a [",
      "a {",
      "She said \u{201C}",
      "She said \u{2018}",
      "Il a dit \u{00AB}",
      "Dijo \u{00BF}",
      "Dijo \u{00A1}",
      "ping @",
      "price: $",
    ])
  func noSeparatorAfterOpener(prior: String) {
    #expect(InsertionSeparator.withLeadingSeparator("Maybe tomorrow.", after: prior) == "Maybe tomorrow.")
  }

  @Test(
    "a straight quote or # opens after whitespace or at the start",
    arguments: ["She said \"", "She said '", "\"", "'", "Line one.\n\"", "post in #", "#"])
  func noSeparatorAfterWordStartOpener(prior: String) {
    #expect(InsertionSeparator.withLeadingSeparator("Maybe.", after: prior) == "Maybe.")
  }

  @Test(
    "a closing quote, a closing bracket or a # suffix keeps the separator",
    arguments: ["She said \"hi\"", "the 'word'", "Call me (maybe)", "a [b]", "I write C#"])
  func separatorAfterCloser(prior: String) {
    #expect(InsertionSeparator.withLeadingSeparator("Then.", after: prior) == " Then.")
  }

  @Test(
    "no separator after Chinese or Japanese, which are written without spaces",
    arguments: [
      ("世界", "你好", "世界"),
      ("明日も晴れます。", "今日はいい天気です。", "明日も晴れます。"),
      ("ですね", "カタカナ", "ですね"),
      ("OK", "今日は", "OK"),
      ("次", "「引用」", "次"),
    ])
  func noSeparatorAfterSpacelessScript(text: String, prior: String, expected: String) {
    #expect(InsertionSeparator.withLeadingSeparator(text, after: prior) == expected)
  }

  /// A character spanning several scalars is judged by its base, not by a mark
  /// riding on it: an ideograph with a variation selector is still Han, and a
  /// Latin letter carrying a combining kana voicing mark is still Latin.
  @Test("Arabic punctuation attaches to the preceding word", arguments: ["،", "؛", "؟"])
  func arabicPunctuation(mark: String) {
    #expect(InsertionSeparator.withLeadingSeparator(mark, after: "مرحبا") == mark)
    #expect(InsertionSeparator.forInsertion("مرحبا" + mark, after: nil, before: mark) == "مرحبا")
  }

  @Test("a multi-scalar character's script is its base scalar's")
  func spacelessScriptReadsTheBaseScalar() {
    #expect(InsertionSeparator.withLeadingSeparator("世界", after: "葛\u{E0100}") == "世界")
    #expect(InsertionSeparator.withLeadingSeparator("next", after: "a\u{3099}") == " next")
  }

  @Test(
    "no separator before full-width punctuation, after any script",
    arguments: ["。", "、", "！", "？", "）", "」", "，"])
  func noSeparatorBeforeFullWidthCloser(text: String) {
    #expect(InsertionSeparator.withLeadingSeparator(text, after: "hello") == text)
  }

  @Test(
    "the separator stays after Latin text and after Korean, which is written with spaces",
    arguments: [("王伟.", "My colleague is"), ("감사합니다", "안녕하세요")])
  func separatorAfterSpacedScript(text: String, prior: String) {
    #expect(InsertionSeparator.withLeadingSeparator(text, after: prior) == " " + text)
  }

  // `withLeadingSeparator` returns before asking about an empty prior text, so
  // only a direct call pins what `endsInOpener` says about one.
  @Test("empty prior text ends in no opener")
  func emptyPriorTextIsNoOpener() {
    #expect(!InsertionSeparator.endsInOpener(""))
  }
}
