import Foundation
import Testing

@testable import BlurtEngine

@Suite("TextShortcutExpander")
struct TextShortcutExpanderTests {
  private let email = TextShortcut(trigger: "personal email", expansion: "me@example.com")
  private let linktree = TextShortcut(
    trigger: "personal link tree", expansion: "https://linktr.ee/someone"
  )
  private let cal = TextShortcut(trigger: "personal cal.com", expansion: "https://cal.com/someone")

  @Test("replaces a trigger mid-sentence, ignoring case")
  func midSentence() {
    let out = TextShortcutExpander.expand(
      "You can reach me at Personal Email anytime.", using: [email]
    )
    #expect(out == "You can reach me at me@example.com anytime.")
  }

  @Test("a dictation that is only the trigger pastes the bare expansion")
  func loneTrigger() {
    #expect(TextShortcutExpander.expand("Personal email.", using: [email]) == "me@example.com")
    #expect(TextShortcutExpander.expand(" personal email ", using: [email]) == " me@example.com ")
  }

  @Test("separators between words are loose: spaces, dots, hyphens, or none")
  func looseSeparators() {
    #expect(
      TextShortcutExpander.expand("my personal Linktree is here", using: [linktree])
        == "my https://linktr.ee/someone is here")
    #expect(
      TextShortcutExpander.expand("book at personal Cal.com.", using: [cal])
        == "book at https://cal.com/someone.")
    #expect(
      TextShortcutExpander.expand("send it to personal-email", using: [email])
        == "send it to me@example.com")
  }

  @Test("never matches across a sentence or clause break")
  func sentenceBreaks() {
    let work = TextShortcut(trigger: "work email", expansion: "me@work.example")
    for text in ["I finished my work. Email me later.", "at work, email is slow", "work! Email"] {
      #expect(TextShortcutExpander.expand(text, using: [work]) == text)
    }
    #expect(TextShortcutExpander.expand("my work.email", using: [work]) == "my me@work.example")
  }

  @Test(
    "a closing quote or bracket after the mark, a line break, an ellipsis, a dash or a CJK mark is a break too",
    arguments: [
      "He said \"finish the work.\" Email me.",
      "my work.) Email me",
      "at work\n\nEmail me",
      "at work\nemail me",
      "I finished my work\u{2026} Email me later.",
      "work \u{2014} email",
      "work\u{3002}email",
    ])
  func otherSentenceBreaks(text: String) {
    let work = TextShortcut(trigger: "work email", expansion: "me@work.example")
    #expect(TextShortcutExpander.expand(text, using: [work]) == text)
  }

  @Test("a trigger with an apostrophe or other symbol matches as spelled")
  func symbolTriggers() {
    let mom = TextShortcut(trigger: "mom's address", expansion: "1 Main St")
    #expect(TextShortcutExpander.expand("send to mom's address", using: [mom]) == "send to 1 Main St")
    #expect(TextShortcutExpander.expand("send to Mom’s address", using: [mom]) == "send to 1 Main St")
    let rnd = TextShortcut(trigger: "R&D budget", expansion: "$2M")
    #expect(TextShortcutExpander.expand("the R&D budget", using: [rnd]) == "the $2M")
  }

  @Test("redacting puts pasted expansions back to their triggers")
  func redactsExpansions() {
    #expect(
      TextShortcutExpander.redactingExpansions(in: "Mail me@example.com.", using: [email])
        == "Mail personal email.")
    #expect(
      TextShortcutExpander.redactingExpansions(in: "Mail me@example.com ", using: [email])
        == "Mail personal email ")
    #expect(
      TextShortcutExpander.redactingExpansions(in: "Mail me@example.com", using: [email])
        == "Mail personal email")
    #expect(TextShortcutExpander.redactingExpansions(in: "nothing here", using: [email]) == "nothing here")
  }

  @Test("redacting catches an expansion whose head the capture clipped")
  func redactsClippedExpansion() {
    #expect(
      TextShortcutExpander.redactingExpansions(in: "ample.com and more", using: [email])
        == "personal email and more")
    // Too short an overlap to tell from coincidence.
    #expect(TextShortcutExpander.redactingExpansions(in: "com and more", using: [email]) == "com and more")
  }

  @Test("a clipped expansion is redacted by its longest tail, not a shorter one it also starts with")
  func redactsLongestClip() {
    let song = TextShortcut(trigger: "song link", expansion: "https://example.com/la-la-la")
    // "la-la-la" and "la-la" are both tails of the expansion the text starts with.
    #expect(TextShortcutExpander.redactingExpansions(in: "la-la-la rest", using: [song]) == "song link rest")
  }

  @Test("redacting is one pass: a trigger put back is not re-read as a clipped expansion")
  func redactsOnce() {
    // The trigger heads its own expansion, so putting it back spells the expansion again.
    let selfHeaded = TextShortcut(trigger: "cal", expansion: "cal.com/me")
    #expect(TextShortcutExpander.redactingExpansions(in: "cal.com/me.com/me", using: [selfHeaded]) == "cal.com/me")
  }

  /// The redacted text rides `stt_prompt` as priming, so a match inside a
  /// longer word garbles the very context it is there to supply.
  @Test("redacting never matches inside a longer word")
  func redactsWholeWordsOnly() {
    let okay = TextShortcut(trigger: "thumbs", expansion: "ok")
    #expect(
      TextShortcutExpander.redactingExpansions(in: "I booked a token for the joker", using: [okay])
        == "I booked a token for the joker")
    #expect(TextShortcutExpander.redactingExpansions(in: "\u{0301}ok", using: [okay]) == "\u{0301}ok")
    #expect(TextShortcutExpander.redactingExpansions(in: "ok, see you", using: [okay]) == "thumbs, see you")

    let name = TextShortcut(trigger: "my name", expansion: "Rupok")
    #expect(
      TextShortcutExpander.redactingExpansions(in: "Rupoks book was great", using: [name])
        == "Rupoks book was great")
    #expect(
      TextShortcutExpander.redactingExpansions(in: "Rupok's book was great", using: [name])
        == "my name's book was great")
  }

  @Test("redacting still catches an expansion glued to punctuation")
  func redactsNextToPunctuation() {
    #expect(
      TextShortcutExpander.redactingExpansions(in: "(https://cal.com/someone).", using: [cal])
        == "(personal cal.com).")
    #expect(
      TextShortcutExpander.redactingExpansions(in: "write to me@example.com, thanks", using: [email])
        == "write to personal email, thanks")
  }

  /// Each side is fenced only where the expansion's own edge is a letter or digit.
  @Test("redacting checks each edge of the expansion on its own")
  func redactsByEachEdge() {
    let thanks = TextShortcut(trigger: "sign off", expansion: "Thanks!")
    #expect(TextShortcutExpander.redactingExpansions(in: "NoThanks! button", using: [thanks]) == "NoThanks! button")
    #expect(TextShortcutExpander.redactingExpansions(in: "Thanks!See you", using: [thanks]) == "sign offSee you")
  }

  @Test("redacting puts the trigger back literally, template characters and all")
  func redactsWithLiteralTrigger() {
    let price = TextShortcut(trigger: "cost $1 \\0", expansion: "one dollar")
    #expect(
      TextShortcutExpander.redactingExpansions(in: "it was one dollar.", using: [price])
        == "it was cost $1 \\0.")
  }

  /// Mirrors `redactsByEachEdge` for a clip: an expansion ending in punctuation
  /// has no word end to protect, so a word glued after the clip doesn't stop it.
  @Test("a clipped expansion ending in punctuation is caught with a word right after it")
  func redactsClippedExpansionEndingInPunctuation() {
    let thanks = TextShortcut(trigger: "sign off", expansion: "Thanks again!")
    #expect(TextShortcutExpander.redactingExpansions(in: "ks again!See you", using: [thanks]) == "sign offSee you")
  }

  @Test("of two equal-length expansions that overlap in the text, the one listed first is put back")
  func redactsEqualLengthOverlapInListOrder() {
    let first = TextShortcut(trigger: "first", expansion: "a.b.")
    let second = TextShortcut(trigger: "second", expansion: ".b.c")
    #expect(TextShortcutExpander.redactingExpansions(in: "see a.b.c now", using: [first, second]) == "see firstc now")
    #expect(TextShortcutExpander.redactingExpansions(in: "see a.b.c now", using: [second, first]) == "see asecond now")
  }

  @Test("a clipped expansion is caught only where it ends a word")
  func redactsClippedExpansionAtWordEnd() {
    let name = TextShortcut(trigger: "my name", expansion: "Rupok Ghosh")
    #expect(
      TextShortcutExpander.redactingExpansions(in: "k Ghosh said hi", using: [name]) == "my name said hi")
    #expect(
      TextShortcutExpander.redactingExpansions(in: "k Ghoshal said hi", using: [name]) == "k Ghoshal said hi")
    #expect(TextShortcutExpander.redactingExpansions(in: "k Ghosh", using: [name]) == "my name")
    #expect(
      TextShortcutExpander.redactingExpansions(in: ".community is great", using: [email])
        == ".community is great")
  }

  @Test("never matches inside a longer word")
  func wholeWords() {
    let text = "That was impersonal emails, honestly."
    #expect(TextShortcutExpander.expand(text, using: [email]) == text)
  }

  @Test("replaces every occurrence, and the longest trigger wins")
  func longestFirst() {
    let work = TextShortcut(trigger: "personal email work", expansion: "me@work.example")
    let out = TextShortcutExpander.expand(
      "personal email work or personal email", using: [email, work]
    )
    #expect(out == "me@work.example or me@example.com")
  }

  /// The store keeps the first of two such triggers; handed both, the expander
  /// makes the same choice rather than one that depends on how it sorts.
  @Test("of two equal-length triggers for the same words, the one listed first wins")
  func equalLengthTriggersInListOrder() {
    let dotted = TextShortcut(trigger: "B.R.B.", expansion: "be right back")
    let plain = TextShortcut(trigger: "brb", expansion: "back soon")
    #expect(TextShortcutExpander.expand("ok brb", using: [dotted, plain]) == "ok be right back")
    #expect(TextShortcutExpander.expand("ok brb", using: [plain, dotted]) == "ok back soon")
  }

  @Test("longest is measured in letters and digits, not separators")
  func longestIgnoresSeparators() {
    let asap = TextShortcut(trigger: "a.s.a.p.", expansion: "as soon as possible")
    let reply = TextShortcut(
      trigger: "asap reply", expansion: "I'll get back to you as soon as I can."
    )
    for shortcuts in [[asap, reply], [reply, asap]] {
      #expect(
        TextShortcutExpander.expand("Sure, asap reply coming.", using: shortcuts)
          == "Sure, I'll get back to you as soon as I can. coming.")
    }
  }

  @Test(
    "a shorter trigger spelled with hyphens or mixed separators never outranks a longer one",
    arguments: ["a-s-a-p", "a. s. a. p.", "A.S.-A.P"])
  func longestIgnoresAnySeparators(spelling: String) {
    let asap = TextShortcut(trigger: spelling, expansion: "as soon as possible")
    let reply = TextShortcut(trigger: "asap reply", expansion: "I'll get back to you as soon as I can.")
    for shortcuts in [[asap, reply], [reply, asap]] {
      #expect(
        TextShortcutExpander.expand("Sure, asap reply coming, asap.", using: shortcuts)
          == "Sure, I'll get back to you as soon as I can. coming, as soon as possible.")
    }
  }

  @Test("an expansion is inserted literally and never re-expanded")
  func literalExpansion() {
    let tricky = TextShortcut(trigger: "price tag", expansion: "$1 \\0 personal email")
    #expect(
      TextShortcutExpander.expand("the price tag", using: [tricky, email])
        == "the $1 \\0 personal email")
  }

  @Test("no shortcuts, or a punctuation-only trigger, leaves the text alone")
  func noOp() {
    #expect(TextShortcutExpander.expand("hello", using: []) == "hello")
    let junk = TextShortcut(trigger: "...", expansion: "x")
    #expect(TextShortcutExpander.expand("wait...", using: [junk]) == "wait...")
  }

  @Test("repeated closing marks keep break semantics without backtracking")
  func repeatedClosingMarks() {
    let work = TextShortcut(trigger: "work email", expansion: "me@work.example")
    let closing = String(repeating: ")", count: 200)
    let broken = "work.\(closing) email"
    #expect(TextShortcutExpander.expand(broken, using: [work]) == broken)
    let unmatched = "work.\(closing)x"
    #expect(TextShortcutExpander.expand(unmatched, using: [work]) == unmatched)
    #expect(TextShortcutExpander.expand("work.\(closing)email", using: [work]) == "me@work.example")
  }

  @Test("triggers with Unicode combining marks and NFD/NFC forms match and keep distinct matchKeys")
  func unicodeCombiningMarksAndNormalization() {
    let nfdTrigger = "cafe\u{0301} email"
    let nfcTrigger = "caf\u{00E9} email"
    #expect(TextShortcut.matchKey(for: nfdTrigger) == TextShortcut.matchKey(for: nfcTrigger))
    #expect(TextShortcut.matchKey(for: nfdTrigger) != TextShortcut.matchKey(for: "cafe email"))

    let nfdShortcut = TextShortcut(trigger: nfdTrigger, expansion: "coffee@example.com")
    #expect(TextShortcutExpander.expand("my \(nfcTrigger)", using: [nfdShortcut]) == "my coffee@example.com")
    #expect(TextShortcutExpander.expand("my \(nfdTrigger)", using: [nfdShortcut]) == "my coffee@example.com")

    let nfcShortcut = TextShortcut(trigger: nfcTrigger, expansion: "coffee@example.com")
    #expect(TextShortcutExpander.expand("my \(nfdTrigger)", using: [nfcShortcut]) == "my coffee@example.com")

    let scripts: [(trigger: String, expansion: String)] = [
      ("नमस्ते ईमेल", "hi@example.com"),
      ("สวัสดี อีเมล", "th@example.com"),
      ("שָׁלוֹם מייל", "he@example.com"),
      ("مَرْحَبًا إيميل", "ar@example.com"),
    ]
    for sample in scripts {
      let shortcut = TextShortcut(trigger: sample.trigger, expansion: sample.expansion)
      #expect(TextShortcutExpander.expand(sample.trigger, using: [shortcut]) == sample.expansion)
    }
  }
}
