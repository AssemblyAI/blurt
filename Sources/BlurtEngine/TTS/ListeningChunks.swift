import Foundation

/// Cuts a selection into the pieces `SelectionSpeaker` reads one request at a
/// time (`AssemblyAISpeechSynthesizer`), rewriting each for listening first
/// when skip-jargon is on. Reading starts after the first piece — kept short
/// (`firstMaxCharacters`) so its rewrite and first audio come back quickly —
/// and the rest are asked for only as the listening reaches them.
///
/// Pack whole paragraphs when they fit. For longer paragraphs, prefer
/// sentence ends so each request reads naturally and the rewrite sees
/// complete thoughts. Only an oversized sentence needs a mid-sentence cut.
enum ListeningChunks {
  /// One request-sized piece of a paragraph. `continuesWord` marks a piece cut
  /// hard out of the middle of a word, which rejoins the one before it with no
  /// separator.
  struct Piece {
    let text: String
    var continuesWord = false
  }

  /// Big enough that a chunk is a few paragraphs (a minute or two of speech),
  /// small enough that its rewrite comes back in a second or two.
  static let maxCharacters = 1_500
  /// The first piece's limit: about a paragraph, the wait before the first word.
  static let firstMaxCharacters = 400

  static func chunks(
    of text: String,
    maxCharacters: Int = maxCharacters,
    firstMaxCharacters: Int = firstMaxCharacters
  ) -> [String] {
    var chunks: [String] = []
    var current = ""
    var limit: Int { chunks.isEmpty ? min(firstMaxCharacters, maxCharacters) : maxCharacters }
    for paragraph in paragraphs(of: text) {
      let trimmed = paragraph.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { continue }
      let pieces =
        trimmed.count <= limit ? [Piece(text: trimmed)] : pieces(of: trimmed, maxCharacters: limit)
      for (index, piece) in pieces.enumerated() {
        let separator = current.isEmpty || piece.continuesWord ? "" : (index == 0 ? "\n\n" : " ")
        if current.count + separator.count + piece.text.count > limit, !current.isEmpty {
          chunks.append(current)
          current = piece.text
        } else {
          current += separator + piece.text
        }
      }
    }
    if !current.isEmpty { chunks.append(current) }
    return chunks
  }

  /// The text's paragraphs: runs of lines between blank ones, whatever the
  /// line ending. Splitting on "\n\n" missed text copied with Windows line
  /// endings — "\r\n" is one `Character` in Swift, so "\r\n\r\n" holds no
  /// "\n\n" — and read the whole selection as one paragraph. A paragraph's own
  /// lines are joined with "\n".
  static func paragraphs(of text: String) -> [String] {
    var paragraphs: [String] = []
    var lines: [Substring] = []
    for line in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
      if line.allSatisfy(\.isWhitespace) {
        if !lines.isEmpty { paragraphs.append(lines.joined(separator: "\n")) }
        lines.removeAll()
      } else {
        lines.append(line)
      }
    }
    if !lines.isEmpty { paragraphs.append(lines.joined(separator: "\n")) }
    return paragraphs
  }
}

// A clause spoken alone can sound like the end of a sentence, so avoid
// cutting at commas. A heading or list item may end with just a line break.
extension ListeningChunks {
  /// A sentence end: terminal punctuation plus closers, looking ahead for
  /// whitespace or the end so "3.5" and "v1.2" don't match. Curly closers are
  /// included because a typographic `.”` is the common case, not an edge case.
  /// Alternatively, any line break: `\R`, not `\n`, because a Windows "\r\n"
  /// is one Character, which a literal `\n` never matches.
  nonisolated(unsafe) private static let boundary = #/[.!?…]["'’”»›)\]]*(?=\s|$)|\R/#

  // Keep abbreviations such as “Dr.” with the words that follow.
  static let minWords = 2

  /// `text` cut at sentence ends into segments of at most `maxCharacters`.
  static func pieces(of text: String, maxCharacters: Int) -> [Piece] {
    var sentences: [String] = []
    var start = text.startIndex
    for match in unsafe text.matches(of: boundary) {
      appendTrimmed(text[start..<match.range.upperBound], to: &sentences)
      start = match.range.upperBound
    }
    appendTrimmed(text[start...], to: &sentences)
    return mergingShort(sentences).flatMap { split($0, maxCharacters: maxCharacters) }
  }

  private static func appendTrimmed(_ piece: Substring, to sentences: inout [String]) {
    if let trimmed = String(piece).trimmedNonEmpty() { sentences.append(trimmed) }
  }

  /// Joins any sentence shorter than `minWords` onto the sentence after it. A
  /// short sentence at the very end joins the one before it instead.
  private static func mergingShort(_ sentences: [String]) -> [String] {
    var merged: [String] = []
    var pending = ""
    for sentence in sentences {
      pending = pending.isEmpty ? sentence : pending + " " + sentence
      if pending.wordCount >= minWords {
        merged.append(pending)
        pending = ""
      }
    }
    if !pending.isEmpty {
      if let last = merged.popLast() {
        merged.append(last + " " + pending)
      } else {
        merged.append(pending)
      }
    }
    return merged
  }

  /// Splits `segment` at the last whitespace at or before `maxCharacters`. A run
  /// with no whitespace in that span is cut hard at the limit. A limit under 1
  /// is read as 1: at 0 no cut moves past the start, and the loop never ends.
  private static func split(_ segment: String, maxCharacters: Int) -> [Piece] {
    let cap = max(1, maxCharacters)
    var pieces: [Piece] = []
    var continuesWord = false
    var rest = Substring(segment)
    while rest.count > cap {
      let limit = rest.index(rest.startIndex, offsetBy: cap)
      let cut = rest[..<limit].lastIndex(where: \.isWhitespace) ?? limit
      if let head = String(rest[..<cut]).trimmedNonEmpty() {
        pieces.append(Piece(text: head, continuesWord: continuesWord))
      }
      continuesWord = !rest[cut].isWhitespace
      rest = rest[cut...].drop(while: \.isWhitespace)
    }
    if let tail = String(rest).trimmedNonEmpty() { pieces.append(Piece(text: tail, continuesWord: continuesWord)) }
    return pieces
  }
}
