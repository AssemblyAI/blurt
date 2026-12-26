import AssemblyAI
import BlurtEngine
import NaturalLanguage
import Synchronization
import os

/// Which of a response's two transcripts is pasted — the enhanced-transcripts
/// switch, and the one place a rewrite that is not a rewrite of the speech
/// (`RewriteGrounding`) is turned away.
extension AssemblyAITranscriber {
  /// Why the verbatim transcript was used, if there is a fallback worth logging.
  enum RewriteFallback: Equatable {
    case unavailable(String)
    case rejected

    init?(response: DictationResponse, chosen: String, enhanced: Bool) {
      guard enhanced, chosen == response.text, chosen != response.llmResponse else {
        return nil
      }
      if let error = response.llmError {
        self = .unavailable(error)
      } else if response.llmResponse.trimmedNonEmpty() != nil {
        self = .rejected
      } else {
        return nil
      }
    }
  }

  /// Reuses a single `NLTagger` behind a lock: initializing `NLTagger(.nameType)`
  /// per continuation dictation costs ~13 ms cold and ~165 µs warm vs ~16 µs reused.
  private final class SharedNameTagger: @unchecked Sendable {
    private let tagger = NLTagger(tagSchemes: [.nameType])

    func firstTag(in sample: String) -> NLTag? {
      tagger.string = sample
      // Single words are too short for automatic language detection. Use the
      // English name model as a positive signal only, never to force lowercase.
      tagger.setLanguage(.english, range: sample.startIndex..<sample.endIndex)
      return tagger.tag(at: sample.startIndex, unit: .word, scheme: .nameType).0
    }
  }

  private static let nameTagger = Mutex<SharedNameTagger?>(nil)

  /// The choice itself, pure: the verbatim transcript, or the rewrite when
  /// enhanced transcripts are on and there is something to rewrite.
  ///
  /// A dictation that caught no speech comes back with an empty `text` — and,
  /// since every request carries the user's style instruction, a rewrite the
  /// model wrote from the instruction alone. Nothing spoken means nothing to
  /// paste, whatever the rewrite says.
  ///
  /// Speech the cleanup rules empty out ("Yeah.") gets the same rewrite — the
  /// instruction's own tail, the user's style preferences word for word, which
  /// on the phone was pasted as a dictation (2026-11-05). `instruction` is what
  /// the request carried; a rewrite that is a run of it, or that says nothing
  /// ("."), is not a rewrite of the speech and loses to the verbatim transcript
  /// (`RewriteGrounding`).
  static func chooseTranscript(verbatim: String, rewrite: String?, enhanced: Bool, instruction: String? = nil)
    -> String
  {
    guard enhanced, verbatim.trimmedNonEmpty() != nil, let rewritten = rewrite.trimmedNonEmpty() else {
      return verbatim
    }
    let continuing = instruction?.contains(CleanupInstruction.continuationRule) == true
    let unstyledContinuation = instruction?.hasSuffix(CleanupInstruction.continuationRule) == true
    if unstyledContinuation, let joined = restoringConjunction(verbatim, rewritten) {
      return joined
    }
    // A case edit alone cannot introduce words the user didn't say.
    let caseOnly = continuing && rewritten.lowercased() == verbatim.lowercased()
    guard caseOnly || RewriteGrounding.isSpeech(rewritten, instruction: instruction) else {
      return verbatim
    }
    // A custom style or transliteration rule after the continuation preference
    // has the final say over spelling and case.
    if unstyledContinuation {
      return preservingName(in: rewritten, original: verbatim)
    }
    return rewritten
  }

  /// A rewrite can drop a connector or even swap "so" for "and". Recover
  /// the spoken version only when the remaining words are the same.
  private static func restoringConjunction(_ original: String, _ rewrite: String) -> String? {
    let connectors = ["and", "but", "so"]
    let first = original.prefix(while: \.isLetter)
    let rest = original.dropFirst(first.count)
    guard connectors.contains(first.lowercased()), rest.first?.isWhitespace == true else {
      return nil
    }
    let words = RewriteGrounding.normalized(String(rest))
    let cleaned = RewriteGrounding.normalized(rewrite)
    guard !words.isEmpty,
      cleaned == words || connectors.contains(where: { $0 != first.lowercased() && cleaned == $0 + " " + words })
    else {
      return nil
    }
    return first.lowercased() + rest
  }

  /// A short utterance can lose even the capitals in an acronym. Restore
  /// only the same word, leaving the rest of the rewrite intact.
  static func preservingName(
    in rewrite: String, original: String, firstTag: (String) -> NLTag? = firstWordTag
  ) -> String {
    let first = original.prefix(while: \.isLetter)
    let edited = rewrite.prefix(while: \.isLetter)
    guard first != edited, first.lowercased() == edited.lowercased(),
      first == "I" || first.dropFirst().contains(where: \.isUppercase)
        || (first.first?.isUppercase == true && isName(firstTag(original)))
    else {
      return rewrite
    }
    return String(first) + rewrite.dropFirst(edited.count)
  }

  private static func firstWordTag(_ text: String) -> NLTag? {
    let sample = String(text.prefix(80))
    return nameTagger.withLock { box in
      let tagger = box ?? SharedNameTagger()
      box = tagger
      return tagger.firstTag(in: sample)
    }
  }

  private static func isName(_ tag: NLTag?) -> Bool {
    tag == .personalName || tag == .placeName || tag == .organizationName
  }

  /// Which of the two transcripts in the response to paste.
  ///
  /// **This is the enhanced-transcripts switch.** The config always asks for the
  /// rewrite, so both transcripts are in hand by the time this runs and the
  /// setting is a pure choice between them: off means paste `text` exactly as
  /// spoken, on means prefer the rewrite. Read once per press
  /// (`PressStyle.rewrite`), so a toggle applies to the next dictation without
  /// rebuilding the transcriber.
  ///
  /// It used to be a *request* switch — an explicit null `llm`, the only off
  /// state the route has, since omitting the instruction merely selects the
  /// service's own default cleanup. Deciding here instead costs a rewrite the
  /// user never sees: with the setting off they still wait out its ~5 s
  /// server-side budget and are still billed for it. What it buys is one request
  /// shape to reason about, and a switch that cannot disagree with the response
  /// it was applied to.
  ///
  /// With the setting on, the rewrite is best-effort, so anything unusable
  /// degrades to the verbatim transcript rather than an error. Blank counts as
  /// unusable alongside null: the service nulls out an empty rewrite, but a ""
  /// slipping through would strand the utterance — the pipeline drops a
  /// whitespace-only transcript to `.idle` without pasting or reporting, wasting
  /// the good verbatim `text` beside it.
  ///
  /// `instruction` is the `llm_instruction` the request carried, so a rewrite
  /// that is that instruction read back (`RewriteGrounding`) is caught here too.
  func transcript(from response: DictationResponse, enhanced: Bool, instruction: String?) -> String {
    let chosen = Self.chooseTranscript(
      verbatim: response.text, rewrite: response.llmResponse, enhanced: enhanced, instruction: instruction
    )
    switch RewriteFallback(response: response, chosen: chosen, enhanced: enhanced) {
    case .unavailable(let error):
      Self.log.warning("llm rewrite unavailable (\(error, privacy: .public)); using verbatim transcript")

    case .rejected:
      Self.log.notice("using the original transcript after checking the rewrite")

    case nil:
      break
    }
    return chosen
  }
}
