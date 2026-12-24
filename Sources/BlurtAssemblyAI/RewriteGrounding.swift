import Foundation
import Synchronization

/// Whether the rewrite in a response is a rewrite of the speech at all.
///
/// The rewrite model has one failure the response cannot flag. Given a
/// transcript its cleanup rules empty out — a lone "Yeah.", an opener it is
/// told to delete — it answers with the tail of its own instruction: the
/// user's style preferences, word for word. A lone "Um." gets a bare ".".
/// Measured against the route on 2026-11-05: 6/6 and 6/6, under every ordering
/// of the instruction tried (the preferences last, the preferences before the
/// closing rule, an explicit "return an empty response"), so the prompt cannot
/// make it go away and `llm_error` stays null. Pasted, the style text landed in
/// the user's message as a dictation.
///
/// The test is on the client: a rewrite is kept only when it says something
/// and is not a run of the instruction, else the verbatim transcript is pasted
/// (`AssemblyAITranscriber.chooseTranscript`) — what was said, cleanup or not.
/// A spoken phrase that happens to sit inside the instruction ("okay", "I don't
/// know") trips the same test and costs that utterance its cleanup, nothing
/// more. The match is on whole words: a reply whose letters merely sit inside
/// an instruction word ("Done." in "abandoned") is speech.
enum RewriteGrounding {
  /// Pre-normalized instruction and its echo-candidate sentences, cached across
  /// dictations because the cleanup instruction rarely changes between presses.
  private struct PreparedInstruction: Sendable {
    let raw: String
    let paddedFull: String
    let paddedSentences: [String]

    init(_ instruction: String) {
      raw = instruction
      paddedFull = " \(RewriteGrounding.normalized(instruction)) "
      paddedSentences = RewriteGrounding.sentences(of: instruction).map { " \($0) " }
    }
  }

  /// An instruction sentence shorter than this, normalized, is something a
  /// person says ("No emojis") and is not held against a rewrite.
  static let sentenceFloor = 12

  /// The last instruction prepared for `isSpeech`, keyed on the raw instruction
  /// string. Same single-entry `Mutex` cache pattern as `TextShortcutExpander`.
  private static let cache = Mutex<PreparedInstruction?>(nil)

  static func isSpeech(_ rewrite: String, instruction: String?) -> Bool {
    let words = normalized(rewrite)
    guard !words.isEmpty else {
      return false
    }
    guard let instruction else {
      return true
    }
    let prepared = preparedInstruction(for: instruction)
    // Both sides are single-spaced words, so padding them with a space makes
    // literal range search match whole words only: "done" is not inside
    // "abandoned". `.literal` avoids grapheme-cluster decoding on normalized text.
    let paddedWords = " \(words) "
    if prepared.paddedFull.range(of: paddedWords, options: .literal) != nil {
      return false
    }
    return !prepared.paddedSentences.contains { paddedWords.range(of: $0, options: .literal) != nil }
  }

  private static func preparedInstruction(for instruction: String) -> PreparedInstruction {
    if let hit = cache.withLock({ $0 }), hit.raw == instruction {
      return hit
    }
    let fresh = PreparedInstruction(instruction)
    cache.withLock { $0 = fresh }
    return fresh
  }

  /// Lowercased letters and digits, single-spaced. Case, punctuation and line
  /// breaks are the model's to change, so they are not what is compared.
  static func normalized(_ text: String) -> String {
    var out = String.UnicodeScalarView()
    var gap = false  // mutate-ok: read only once `out` is non-empty, after a scalar resets it
    for scalar in text.lowercased().unicodeScalars {
      guard CharacterSet.alphanumerics.contains(scalar) else {
        gap = true
        continue
      }
      if gap, !out.isEmpty { out.append(" ") }
      gap = false
      out.append(scalar)
    }
    return String(out)
  }

  /// The instruction's sentences, normalized, those long enough to be an echo
  /// rather than a phrase.
  static func sentences(of instruction: String) -> [String] {
    instruction
      .split { $0 == "." || $0 == "\n" || $0 == ":" || $0 == ";" }
      .map { normalized(String($0)) }
      .filter { $0.count >= sentenceFloor }
  }
}
