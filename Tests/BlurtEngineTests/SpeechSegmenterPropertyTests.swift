import Testing

@testable import AssemblyAI

/// `SpeechSegmenter.segments` over generated text: abbreviations, decimals,
/// quoted and bracketed sentence ends, line breaks, runaway sentences. Seeded,
/// so a failure replays exactly.
@Suite("SpeechSegmenter properties")
struct SpeechSegmenterPropertyTests {
  static let tokens = [
    "Hello", "world", "it", "works.", "Really?", "Yes!", "Dr.", "e.g.", "3.5", "v1.2", "“Quoted.”", "(aside.)",
    "'single.'", "end…", "a,", "clause,", "Heading", "日本語。", "😀", "café", "wait...", "!?",
    String(repeating: "x", count: 45),
  ]
  static let separators = [" ", " ", " ", " ", "  ", "\n", "\n\n", "\t", " \n "]

  static func text(_ rng: inout Seeded) -> String {
    var text = Int.random(in: 0..<4, using: &rng) == 0 ? " " : ""
    for index in 0..<Int.random(in: 0...40, using: &rng) {
      if index > 0 { text += separators.randomElement(using: &rng) ?? " " }
      text += tokens.randomElement(using: &rng) ?? ""
    }
    return text + (Int.random(in: 0..<4, using: &rng) == 0 ? "\n" : "")
  }

  /// The text with its whitespace gone: what the segments must hold between them.
  static func ink(_ text: some StringProtocol) -> String { String(text.filter { !$0.isWhitespace }) }

  @Test("no text is lost, duplicated or reordered, and every segment is trimmed and within the cap")
  func conservesText() {
    var rng = Seeded(name: "SpeechSegmenter.conserves")
    for _ in 0..<5_000 {
      let text = Self.text(&rng)
      let cap = [1, 2, 5, 20, 60, 400].randomElement(using: &rng) ?? 400
      let segments = SpeechSegmenter.segments(of: text, maxCharacters: cap)
      let context = "cap \(cap): \(text.debugDescription) → \(segments)"
      #expect(Self.ink(segments.joined()) == Self.ink(text), "\(context)")
      for segment in segments {
        #expect(!segment.isEmpty && segment.trimmedNonEmpty() == segment, "\(context)")
        #expect(segment.count <= cap, "\(context)")
        #expect(!segment.contains("\n"), "\(context)")
      }
    }
  }

  @Test("under a cap the text fits, every segment has two words unless the whole text has fewer")
  func twoWords() {
    var rng = Seeded(name: "SpeechSegmenter.twoWords")
    for _ in 0..<5_000 {
      let text = Self.text(&rng)
      let segments = SpeechSegmenter.segments(of: text, maxCharacters: max(1, text.count))
      let context = "\(text.debugDescription) → \(segments)"
      if SpeechSegmenter.wordCount(text) < SpeechSegmenter.minWords {
        #expect(segments.count <= 1, "\(context)")
      } else {
        for segment in segments {
          #expect(SpeechSegmenter.wordCount(segment) >= SpeechSegmenter.minWords, "\(context)")
        }
      }
    }
  }

  @Test("under a cap the text fits, segmenting the segments again, one per line, changes nothing")
  func idempotent() {
    var rng = Seeded(name: "SpeechSegmenter.idempotent")
    for _ in 0..<5_000 {
      let text = Self.text(&rng)
      let segments = SpeechSegmenter.segments(of: text, maxCharacters: max(1, text.count))
      let again = SpeechSegmenter.segments(of: segments.joined(separator: "\n"), maxCharacters: max(1, text.count))
      #expect(again == segments, "\(text.debugDescription)")
    }
  }
}
