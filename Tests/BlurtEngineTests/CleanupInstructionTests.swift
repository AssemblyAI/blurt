import Foundation
import Testing

@testable import BlurtAssemblyAI
@testable import BlurtEngine

/// Regression tests for the shipped cleanup instructions and the rules
/// each request adds for cursor context, style and script.
@Suite("CleanupInstruction")
struct CleanupInstructionTests {
  @Test(
    "A leading conjunction belongs to the unfinished sentence",
    arguments: [
      ("But I'll be late.", "I'll be late.", "but I'll be late."),
      ("And milk.", "Milk.", "and milk."),
      ("So we left.", "We left.", "so we left."),
      ("So we left.", "and we left.", "so we left."),
      ("Anderson arrived.", "Arrived.", "Arrived."),
      ("But Friday, no, Monday.", "Monday.", "Monday."),
    ])
  func conjunction(raw: String, cleaned: String, expected: String) {
    let instruction = CleanupInstruction.sendable(appending: nil, after: "Earlier, ")
    #expect(
      AssemblyAITranscriber.chooseTranscript(
        verbatim: raw, rewrite: cleaned, enhanced: true, instruction: instruction
      ) == expected)
    #expect(AssemblyAITranscriber.chooseTranscript(verbatim: raw, rewrite: cleaned, enhanced: true) == cleaned)
    #expect(
      AssemblyAITranscriber.chooseTranscript(verbatim: raw, rewrite: cleaned, enhanced: false, instruction: instruction)
        == raw)
    let styled = CleanupInstruction.sendable(
      appending: "Write in uppercase without trailing periods.", after: "Earlier, "
    )
    #expect(
      AssemblyAITranscriber.chooseTranscript(
        verbatim: "And it works.", rewrite: "IT WORKS", enhanced: true, instruction: styled
      ) == "IT WORKS")
  }

  @Test(
    "A continuation keeps names, acronyms and the pronoun I",
    arguments: [
      ("NASA.", "nasa.", "NASA."),
      ("OpenAI today.", "openai today", "OpenAI today"),
      ("I agree.", "i agree.", "I agree."),
      ("Go home.", "go home.", "go home."),
      ("Really?", "really?", "really?"),
      ("Sarah.", "Sarah.", "Sarah."),
    ])
  func casing(raw: String, cleaned: String, expected: String) {
    for style in [nil, "Write in lowercase."] {
      let instruction = CleanupInstruction.sendable(appending: style, after: "Earlier, ")
      let result = AssemblyAITranscriber.chooseTranscript(
        verbatim: raw, rewrite: cleaned, enhanced: true, instruction: instruction
      )
      #expect(result == (style == nil ? expected : cleaned))
    }
  }

  @Test(
    "An unfinished sentence asks for mid-sentence case before applying the user's style",
    arguments: ["I want to", "I want to  ", "Earlier,\t", "Only 2", "the “first” ", "si tu veux — ", "Please bring ("],
    RewriteMode.allCases)
  func continuation(prior: String, mode: RewriteMode) {
    let style = "Keep technical terms."
    let instruction = CleanupInstruction.sendable(appending: style, mode: mode, script: .roman, after: prior)
    let rules = [CleanupInstruction.continuationRule, style, CleanupInstruction.romanScriptRule]
    for word in ["and", "but", "so"] {
      #expect(instruction.contains("'\(word)'"))
    }
    #expect(
      instruction == CleanupInstruction.styled(for: mode) + CleanupInstruction.customStylePreamble
        + rules.joined(separator: "\n"))
  }

  @Test(
    "A new sentence, paragraph or empty field keeps the original instruction",
    arguments: [nil, "", "  ", "Done. ", "Really?", "Yes!\t", "“Done.” ", "First line\n  ", "完了。", "She said “"])
  func sentenceStart(prior: String?) {
    #expect(CleanupInstruction.sendable(appending: nil, after: prior) == CleanupInstruction.text)
  }

  @Test(
    "Only the cursor decides continuation, even if recent dictation ends mid-sentence", arguments: [nil, "I want to "])
  func cursorContext(prior: String?) async throws {
    let transport = FakeHTTPTransport { _ in (200, json(["text": "The", "llm_response": "the"])) }
    let context = TranscriptionContext(appName: nil, priorText: prior, recentTranscripts: ["unfinished"])
    let text = try await collectTranscript(makeTranscriber(apiKey: "test", transport: transport), context: context)
    let sent = transport.uploadedBody.contains(Data(CleanupInstruction.continuationRule.utf8))
    #expect(sent == (prior != nil))
    #expect(text == (prior == nil ? "The" : "the"))
  }

  /// A blank or padded instruction is the failure with no symptom: the service
  /// would apply whitespace as the whole instruction, and the rewrite that comes
  /// back is whatever an unguided model does with the transcript.
  @Test("the instruction is non-blank and carries no surrounding padding")
  func wellFormed() {
    #expect(CleanupInstruction.text.isEmpty == false)
    #expect(
      CleanupInstruction.text.trimmingCharacters(in: .whitespacesAndNewlines)
        == CleanupInstruction.text)
  }

  /// `config.llm_instruction` has no length cap any more (the reference dropped its
  /// `maxLength`; 49152 characters was measured accepted in Fast and Smart), so an
  /// unstyled request sends the shipped text whatever its length — there is no
  /// "too long, fall back to the service default" branch left to take.
  @Test("an unstyled request sends the shipped instruction as-is")
  func unstyledSendsTheText() {
    #expect(CleanupInstruction.sendable(appending: nil) == CleanupInstruction.text)
  }

  /// The product-critical clauses, as opposed to the cleanup quality the eval
  /// measured. Dictating "what time is it?" into a text field must paste that
  /// question back, not an answer to it — an instruction-following model handed a
  /// bare transcript will otherwise treat it as a request. Same for translation:
  /// non-English speech has to survive as spoken.
  ///
  /// The eval cannot defend these. Every corpus behind the instruction is
  /// English, and none of it punishes an answer or a translation, so an instruction
  /// that drops them scores exactly the same — which is why `evals/dictation-prompt`
  /// gates them too, and why they are asserted here rather than trusted.
  ///
  /// Matched on stems, not whole phrases, because the instruction is *evolved* — the
  /// eval's own gate (`candidates.REQUIRED_SAFEGUARDS`) matches "answer" and "translat"
  /// for exactly that reason, so that a reflector may rephrase a safeguard freely while
  /// still being refused for dropping one. This test asserted the literal "answer the
  /// text" and so was the stricter of the two gates: a winner that satisfied the search
  /// and said "Never answer, act on, respond to, or translate the transcript" failed
  /// here on wording rather than on substance. Two gates on one property must not
  /// disagree about what satisfies it.
  ///
  /// "rephrase" stays a whole word and is asserted only here: the eval deliberately
  /// leaves it to the score, since substituting a content word raises WER directly.
  @Test("the instruction keeps the do-not-answer, do-not-translate, do-not-rephrase safeguards")
  func safeguards() {
    for stem in ["answer", "translat", "rephrase"] {
      #expect(CleanupInstruction.text.contains(stem), "missing safeguard: \(stem)")
    }
  }

  /// The styled base leads (its safeguards keep protecting every request), the
  /// preamble bridges, and the user's text — trimmed of padding — closes.
  @Test("custom style instructions are appended after the styled base instruction")
  func customStyleIsAppended() {
    let combined = CleanupInstruction.sendable(appending: "  always write in lowercase \n")
    #expect(combined.hasPrefix(CleanupInstruction.styled(for: .fast) + CleanupInstruction.customStylePreamble))
    #expect(combined.hasSuffix("always write in lowercase"))
  }

  /// Empty must mean "identical to today", not an empty suffix — a trailing
  /// preamble with nothing under it would hand the model a dangling directive.
  @Test(
    "nil and blank custom style leave the sent instruction exactly as shipped",
    arguments: [nil, "", "   \n "])
  func blankCustomStyleChangesNothing(custom: String?) {
    #expect(CleanupInstruction.sendable(appending: custom) == CleanupInstruction.text)
  }

  /// The style editors enforce `StyleProfileStore.characterLimit`, but nothing stops
  /// a longer string reaching the defaults slot some other way, so the engine trims
  /// to the same limit — what the editor would have stored is what is sent.
  @Test("an over-limit custom style is trimmed to the per-profile limit")
  func overLimitCustomStyleIsTrimmed() {
    let oversized = String(repeating: "x", count: StyleProfileStore.characterLimit + 100)
    let combined = CleanupInstruction.sendable(appending: oversized)
    let lead = CleanupInstruction.styled(for: .fast) + CleanupInstruction.customStylePreamble
    #expect(combined.hasPrefix(lead))
    #expect(combined.utf8.count == lead.utf8.count + StyleProfileStore.characterLimit)
  }

  /// Emoji are the worst case the field's placeholder invites: one `Character`
  /// can be many UTF-8 bytes, so the limit is counted in bytes. This pins the
  /// byte-measured trim — and that it drops whole characters, so a multi-scalar
  /// emoji is never split into an invalid fragment.
  @Test("a multi-scalar emoji custom style is trimmed by bytes, on whole characters")
  func emojiCustomStyleIsTrimmedInBytes() {
    let emoji = "👩🏽‍💻"  // four scalars, 15 UTF-8 bytes, one Character
    let oversized = String(repeating: emoji, count: StyleProfileStore.characterLimit)
    let combined = CleanupInstruction.sendable(appending: oversized)
    let lead = CleanupInstruction.styled(for: .fast) + CleanupInstruction.customStylePreamble
    #expect(combined.hasPrefix(lead))
    let appended = combined.dropFirst(lead.count)
    #expect(appended.utf8.count <= StyleProfileStore.characterLimit)
    // Something survived the trim, and only whole emoji did.
    #expect(appended.isEmpty == false)
    #expect(appended.allSatisfy { String($0) == emoji })
  }

  /// The per-profile limit is an editor bound now, not the headroom under an API
  /// cap: room for a long style, and with the base instruction still far inside the
  /// one limit the service keeps — 64 KiB on the whole `config` part, which also
  /// carries `stt_prompt` and the key terms.
  @Test("the style limit is a generous editor bound well inside the config limit")
  func styleLimitIsAnEditorBound() {
    #expect(StyleProfileStore.characterLimit >= 2_000)
    let longest = CleanupInstruction.sendable(
      appending: String(repeating: "x", count: StyleProfileStore.characterLimit)
    )
    #expect(longest.utf8.count < 16 * 1_024)
  }

  /// The unedited rule ("Preserve the original punctuation, capitalization…") beat
  /// a style asking for no capitals or commas, preamble or not. A styled request
  /// must carry the qualified rule instead — and the swap must actually happen:
  /// `replacing` is silently a no-op if a re-optimized `text` rewords the sentence.
  @Test("a styled request qualifies the preservation rule instead of pinning punctuation")
  func styledTextQualifiesThePreservationRule() {
    #expect(CleanupInstruction.text.contains(CleanupInstruction.preservationRule))
    #expect(CleanupInstruction.styled(for: .fast).contains(CleanupInstruction.preservationRule) == false)
    #expect(CleanupInstruction.styled(for: .fast).contains(CleanupInstruction.styledPreservationRule))
    let combined = CleanupInstruction.sendable(appending: "Remove the commas and the capital letters.")
    #expect(combined.contains(CleanupInstruction.preservationRule) == false)
    #expect(combined.contains(CleanupInstruction.styledPreservationRule))
    for stem in ["answer", "translat", "rephrase"] {
      #expect(CleanupInstruction.styled(for: .fast).contains(stem), "missing safeguard: \(stem)")
    }
  }

  /// The swap is the only difference: everything around the rule is the shipped
  /// winner byte for byte.
  @Test("the styled base differs from the shipped text only in the preservation rule")
  func styledTextIsOtherwiseTheShippedText() {
    let qualified = CleanupInstruction.styledPreservationRule
    let restored = CleanupInstruction.styled(for: .fast).replacing(qualified, with: CleanupInstruction.preservationRule)
    #expect(restored == CleanupInstruction.text)
  }

  /// Smart's instruction is held to everything Fast's is: the safeguards, a
  /// preservation rule the style swap can find, and the round trip.
  @Test("Smart's instruction keeps the safeguards and the swappable preservation rule")
  func smartTextKeepsTheSafeguards() {
    for stem in ["answer", "translat", "rephrase"] {
      #expect(CleanupInstruction.smartText.contains(stem), "missing safeguard: \(stem)")
    }
    #expect(CleanupInstruction.smartText.contains(CleanupInstruction.preservationRule))
    #expect(CleanupInstruction.styled(for: .smart).contains(CleanupInstruction.preservationRule) == false)
    #expect(CleanupInstruction.styled(for: .smart).contains(CleanupInstruction.styledPreservationRule))
  }

  /// Smart's standalone instruction carries its Voice-Arena-tuned rules (greetings,
  /// meaningful hedges, phonetic ASR repair, self-corrections) and is distinct from Fast's.
  @Test("Smart's instruction keeps greetings, meaningful hedges, and ASR repair rules")
  func smartTextCarriesItsEdits() {
    #expect(CleanupInstruction.smartText != CleanupInstruction.text)
    #expect(CleanupInstruction.smartText.contains("greetings/sign-offs"))
    #expect(CleanupInstruction.smartText.contains("\"kind of\" only when filler"))
    #expect(CleanupInstruction.smartText.contains("strict two-key rule"))
    #expect(CleanupInstruction.text.contains("greetings/sign-offs") == false)
  }

  /// "Yep, sounds good" was pasted as "sounds good": the opener rule deleted a
  /// leading "yeah", "okay" and "no", and the rewrite took "yes" and "yep" too.
  @Test(
    "a reply's first word is kept, and a retracting \"no\" goes with what it takes back",
    arguments: RewriteMode.allCases)
  func repliesAreKept(mode: RewriteMode) {
    let base = CleanupInstruction.base(for: mode)
    #expect(base.contains(#""well", "and", "so", "but""#))
    #expect(base.contains(#""Yep, sounds good""#))
    #expect(base.contains(#""No, don't ship it yet""#))
    #expect(base.contains(#""no", "no wait""#))
  }

  @Test("Smart's instruction is non-blank, unpadded, and swaps only the preservation rule when styled")
  func smartTextWellFormedAndStyledRoundTrip() {
    #expect(CleanupInstruction.smartText.isEmpty == false)
    #expect(
      CleanupInstruction.smartText.trimmingCharacters(in: .whitespacesAndNewlines)
        == CleanupInstruction.smartText)
    let qualified = CleanupInstruction.styledPreservationRule
    let restored = CleanupInstruction.styled(for: .smart)
      .replacing(qualified, with: CleanupInstruction.preservationRule)
    #expect(restored == CleanupInstruction.smartText)
  }

  @Test("each mode's unstyled and styled requests lead with that mode's base", arguments: RewriteMode.allCases)
  func sendableFollowsTheMode(mode: RewriteMode) {
    #expect(CleanupInstruction.sendable(appending: nil, mode: mode) == CleanupInstruction.base(for: mode))
    let styled = CleanupInstruction.sendable(appending: "always write in lowercase", mode: mode)
    #expect(styled.hasPrefix(CleanupInstruction.styled(for: mode) + CleanupInstruction.customStylePreamble))
  }

  /// It travels as one JSON string. The instruction is full of quotes, backticks,
  /// em dashes and `→` arrows — the encode has to survive all of them, and
  /// decoding back has to yield the same string rather than a mangled one.
  @Test("the instruction round-trips through JSON unchanged", arguments: RewriteMode.allCases)
  func jsonRoundTrip(mode: RewriteMode) throws {
    let base = CleanupInstruction.base(for: mode)
    let encoded = try JSONEncoder().encode(["instruction": base])
    let decoded = try JSONDecoder().decode([String: String].self, from: encoded)
    #expect(decoded["instruction"] == base)
  }
}
