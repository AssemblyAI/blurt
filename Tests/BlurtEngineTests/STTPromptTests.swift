import Foundation
import Testing

@testable import AssemblyAI
@testable import BlurtAssemblyAI
@testable import BlurtEngine

/// The context→prompt contract. `text` reads exactly two fields of the context —
/// `recentTranscripts` and `priorText` — so these cases are as much about what
/// the request *omits* as what it carries; the scope suite below pins the
/// omissions signal by signal.
@Suite("STTPrompt")
struct STTPromptTests {
  /// One `text(context:)` expectation. Parameterizing these (rather than a
  /// `@Test` apiece) keeps the whole context→prompt contract in one readable table
  /// and gives per-case failure output.
  struct Case: Sendable, CustomTestStringConvertible {
    let name: String
    let context: TranscriptionContext?
    let expected: String
    var testDescription: String { name }
  }

  static let cases: [Case] = [
    Case(name: "nil context → no prompt", context: nil, expected: ""),
    Case(
      name: "empty context → no prompt",
      context: TranscriptionContext(appName: nil, priorText: nil),
      expected: ""
    ),
    Case(
      name: "whitespace-only prior text → no prompt",
      context: TranscriptionContext(appName: nil, priorText: "  \n\t"),
      expected: ""
    ),
    Case(
      name: "prior text alone → that text, verbatim",
      context: TranscriptionContext(appName: nil, priorText: "and then the build finished"),
      expected: "and then the build finished"
    ),
    Case(
      name: "prior text is trimmed",
      context: TranscriptionContext(appName: nil, priorText: "  hello  "),
      expected: "hello"
    ),
    Case(
      name: "newlines inside the prior chunk are preserved",
      context: TranscriptionContext(appName: nil, priorText: "Dear Sam,\n\nthanks for"),
      expected: "Dear Sam,\n\nthanks for"
    ),
    Case(
      name: "recent dictations alone → the history, oldest first",
      context: TranscriptionContext(
        appName: nil, priorText: nil, recentTranscripts: ["First one.", "Second one."]
      ),
      expected: "First one.\nSecond one."
    ),
    Case(
      name: "history then prior chunk — the prior chunk is last",
      context: TranscriptionContext(
        appName: nil, priorText: "thanks for", recentTranscripts: ["First one."]
      ),
      expected: "First one.\nthanks for"
    ),
    Case(
      name: "blank history entries are dropped, not joined as empty lines",
      context: TranscriptionContext(
        appName: nil, priorText: nil, recentTranscripts: ["real", "   ", "\n", "also real"]
      ),
      expected: "real\nalso real"
    ),
    Case(
      name: "every other signal, no history and no prior text → no prompt",
      context: TranscriptionContext(
        appName: "Slack",
        priorText: nil,
        windowTitle: "#eng-backend",
        fieldLabel: "Message",
        selectedText: "the draft",
        keyTerms: ["Blurt"]
      ),
      expected: ""
    ),
  ]

  @Test("text maps the history and the prior chunk to one ordered prompt", arguments: cases)
  func text(_ c: Case) {
    #expect(STTPrompt.text(context: c.context) == c.expected)
  }

  @Test("history a prior chunk already carries is not sent twice")
  func dedupesHistoryAlreadyInThePriorChunk() {
    // The ordinary continuous-dictation case: dictation 1 pasted "Let's ship
    // Friday." into the composer, so press 2 reads it back as the prior chunk while
    // it is also the newest history entry. Sent as both, the model sees one
    // utterance twice over.
    let context = TranscriptionContext(
      appName: "Slack",
      priorText: "Let's ship Friday. ",
      recentTranscripts: ["Morning all.", "Let's ship Friday."]
    )
    #expect(STTPrompt.text(context: context) == "Morning all.\nLet's ship Friday.")
  }

  @Test("a whole run of dictations into one field collapses, not just the last")
  func dedupesEveryTurnThePriorChunkCarries() {
    // Three dictations into the same composer: the prior chunk is all three, so all
    // three history entries are already spoken for.
    let context = TranscriptionContext(
      appName: "Slack",
      priorText: "One. Two. Three.",
      recentTranscripts: ["Older elsewhere.", "One.", "Two.", "Three."]
    )
    #expect(STTPrompt.text(context: context) == "Older elsewhere.\nOne. Two. Three.")
  }

  @Test("dedupe stops at the first entry the prior chunk doesn't carry")
  func dedupeStopsAtAnInterruptedRun() {
    // The user typed, or moved to another field, between dictations: only the tail
    // of the run is in the chunk, and everything before it is genuine history the
    // chunk cannot speak for — including text that appears earlier in the field.
    let context = TranscriptionContext(
      appName: "Slack",
      priorText: "Two. typed by hand. Three.",
      recentTranscripts: ["Two.", "Three."]
    )
    #expect(STTPrompt.text(context: context) == "Two.\nTwo. typed by hand. Three.")
  }

  @Test("history that merely resembles the prior chunk is still sent")
  func keepsHistoryThatIsNotASuffix() {
    // Suffix, not "contains": text the user dictated earlier and that happens to
    // appear mid-field is not what this utterance continues from.
    let context = TranscriptionContext(
      appName: "Slack",
      priorText: "Ship it. Then follow up.",
      recentTranscripts: ["Ship it."]
    )
    #expect(STTPrompt.text(context: context) == "Ship it.\nShip it. Then follow up.")
  }

  @Test("a history entry inside a longer word is still sent")
  func keepsHistoryThatIsOnlyTheTailOfALongerWord() {
    // "he" dictated as one utterance, while the field in front of the caret ends
    // in "the" — the same letters, but no paste ever happened here: a paste can
    // only follow whitespace, abut an opener, or open the field, and the match
    // here follows "t". Both utterances belong on the wire.
    let context = TranscriptionContext(
      appName: "Slack",
      priorText: "the",
      recentTranscripts: ["he"]
    )
    #expect(STTPrompt.text(context: context) == "he\nthe")
  }

  @Test("a paste abutting an opener still collapses")
  func dedupesPasteAbuttingAnOpener() {
    // The user typed the bracket and then dictated: the paste abutted the opener
    // with no separator (InsertionSeparator's opener case), so the field really
    // does carry this utterance and the history entry is spoken for.
    let context = TranscriptionContext(
      appName: "Slack",
      priorText: "call me (maybe",
      recentTranscripts: ["maybe"]
    )
    #expect(STTPrompt.text(context: context) == "call me (maybe")
  }

  @Test("a paste at the very start of the field still collapses")
  func dedupesPasteThatOpenedTheField() {
    // The first dictation into an empty field carries no separator at all, so a
    // match with nothing before it is the paste, not a coincidence.
    let context = TranscriptionContext(
      appName: "Slack",
      priorText: "cat",
      recentTranscripts: ["cat"]
    )
    #expect(STTPrompt.text(context: context) == "cat")
  }

  @Test("a paste that opens with a closer still collapses")
  func dedupesPasteOpeningWithACloser() {
    // A dictated "." closes the sentence before the caret with no separator
    // (InsertionSeparator's closer case), so the field really does end in this
    // utterance even though a letter sits right before it.
    let context = TranscriptionContext(
      appName: "Slack",
      priorText: "say hello.",
      recentTranscripts: ["."]
    )
    #expect(STTPrompt.text(context: context) == "say hello.")
  }

  @Test("a history deeper than the cap is fitted, keeping the newest")
  func fitsTheCharacterCapKeepingTheNewest() {
    // 40 entries of ~200 characters is well past 4096, so most must go. There is no
    // turn cap any more — this budget is the only limit, and unlike the field it
    // replaced the server *rejects* an over-cap prompt instead of trimming it, so
    // getting this wrong is a 400 on every dictation rather than a long request.
    let history = (1...40).map { "\($0) " + String(repeating: "word ", count: 39) + "word" }
    let prompt = STTPrompt.text(
      context: TranscriptionContext(appName: nil, priorText: nil, recentTranscripts: history)
    )
    #expect(prompt.unicodeScalars.count <= DictationPrompt.characterCap)
    // A contiguous newest run, separators and all: the newest entry is last, and no
    // older one was skipped to squeeze a shorter one in behind it.
    let kept = prompt.components(separatedBy: DictationPrompt.separator)
    #expect(kept.last == history.last)
    #expect(kept == Array(history.suffix(kept.count)))
  }

  @Test("the whole history goes when it fits, however many entries that is")
  func keepsEveryEntryThatFits() {
    // The removed `recentTurnCap` (99) would have dropped the oldest of these; the
    // 100-turn limit it answered to belonged to `conversation_context` and does not
    // exist on this field. Short entries, so 120 of them fit the scalar budget.
    let history = (1...120).map { "u\($0)" }
    let prompt = STTPrompt.text(
      context: TranscriptionContext(
        appName: nil, priorText: "at the cursor", recentTranscripts: history
      )
    )
    #expect(prompt.components(separatedBy: DictationPrompt.separator).count == 121)
    #expect(prompt.hasSuffix("\nat the cursor"))
  }

  @Test("the separators are charged against the cap, not sent on top of it")
  func countsSeparatorsAgainstTheCap() {
    // Every join spends a scalar. Entries sized so the text alone is exactly the
    // cap: if the separators rode for free the prompt would go out over it, and the
    // request would 400 before the audio was read.
    let history = (1...64).map { _ in String(repeating: "a", count: 64) }
    let prompt = STTPrompt.text(
      context: TranscriptionContext(appName: nil, priorText: nil, recentTranscripts: history)
    )
    #expect(prompt.unicodeScalars.count <= DictationPrompt.characterCap)
  }

  @Test("the cap counts scalars, the unit the server counts")
  func countsScalarsRatherThanGraphemes() {
    // Measured, not inferred: 820 family emoji is 820 grapheme clusters but 4100
    // scalars, and the service rejects it — `stt_prompt: String should have at most
    // 4096 characters`. Swift's `String.count` counts graphemes, so a cap enforced
    // in those units would pass this string straight through to a 400.
    let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}"  // 1 grapheme, 5 scalars
    let prompt = STTPrompt.text(
      context: TranscriptionContext(
        appName: nil, priorText: String(repeating: family, count: 820)
      )
    )
    #expect(prompt.unicodeScalars.count <= DictationPrompt.characterCap)
    #expect(prompt.count < DictationPrompt.characterCap)  // graphemes alone would have fit
  }

  @Test("a single over-long entry is clipped to the cap, keeping its tail")
  func clipsOneHugeTurnToTheCap() {
    // `FocusCapture` clips far shorter than this, but the cap is enforced here
    // rather than assumed of the caller. The *tail* is what survives: the
    // utterance continues from the text nearest the cursor, so the oldest end is
    // the part worth losing. Dropping it instead would send no context at all,
    // which is strictly worse.
    let longPrior = String(repeating: "word ", count: 2_000) + "end"
    let prompt = STTPrompt.text(
      context: TranscriptionContext(appName: nil, priorText: longPrior)
    )
    #expect(prompt.unicodeScalars.count == DictationPrompt.characterCap)
    #expect(prompt.hasSuffix("end"))
    #expect(!prompt.contains(DictationPrompt.separator))
  }

  @Test("an older entry that exactly fills what's left, its separator counted, is kept")
  func keepsAnOlderTurnThatExactlyFits() {
    // "newest" is 6 scalars; the older turn and the one separator take the rest.
    let old = String(repeating: "a", count: DictationPrompt.characterCap - 7)
    let prompt = DictationPrompt.fitted([old, "newest"])
    #expect(prompt == old + DictationPrompt.separator + "newest")
    #expect(prompt.unicodeScalars.count == DictationPrompt.characterCap)
  }

  @Test("an older entry that doesn't fit is dropped whole, never half-sent")
  func doesNotClipOlderTurns() {
    // Half a sentence read as continuous text is worse than a shorter prompt: the
    // model would take the truncation for how the speaker actually talks.
    // Sized so the two newer entries fit and this one cannot.
    let old = String(repeating: "a", count: DictationPrompt.characterCap - 6)
    let prompt = STTPrompt.text(
      context: TranscriptionContext(
        appName: nil, priorText: "newest", recentTranscripts: [old, "middle"]
      )
    )
    #expect(prompt == "middle\nnewest")
  }
}
