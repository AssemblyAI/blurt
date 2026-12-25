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
    if let stop = tail.prefix(limit / 3).firstIndex(where: { ".!?。！？".contains($0) }) {
      let after = String(tail[stop...].dropFirst().drop(while: \.isWhitespace))
      if !after.isEmpty {
        return after
      }
    }
    let words = tail.drop { !$0.isWhitespace }.drop(while: \.isWhitespace)
    return "…" + (words.isEmpty ? tail.suffix(limit - 1) : words)
  }
}
