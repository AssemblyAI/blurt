/// Shared formatting for live dictation previews displayed while recording.
/// Previews are revisable display text only; never insert or save them.
public enum LivePreviewText: Sendable {
  /// Fits the newest phrase of a growing preview into a fixed character budget.
  /// Multiline head truncation keeps the opening lines and truncates only the
  /// last line, so this trims from the leading edge instead, preferring a
  /// sentence boundary in the first third of the tail and otherwise breaking at
  /// a word boundary prefixed with an ellipsis.
  public static func latestWords(_ text: String, limit: Int) -> String {
    guard limit > 0 else {
      return ""
    }
    let tail = text.suffix(limit)
    guard tail.startIndex != text.startIndex else {
      return text
    }
    let leading = tail.prefix(limit / 3)
    if let stop = leading.indices.first(where: { isSentenceStop(at: $0, in: tail) }) {
      let after = String(tail[stop...].dropFirst().drop(while: \.isWhitespace))
      if !after.isEmpty {
        return after
      }
    }
    let words = tail.drop { !$0.isWhitespace }.drop(while: \.isWhitespace)
    return "…" + (words.isEmpty ? tail : words)
  }

  /// A period followed immediately by a letter or digit is not a safe cut:
  /// it may belong to a domain name, abbreviation or decimal number.
  private static func isSentenceStop(at index: String.Index, in text: Substring) -> Bool {
    let mark = text[index]
    guard ".!?。！？".contains(mark) else {
      return false
    }
    let next = text.index(after: index)
    if mark == ".", next != text.endIndex {
      return !text[next].isLetter && !text[next].isNumber
    }
    return true
  }
}
