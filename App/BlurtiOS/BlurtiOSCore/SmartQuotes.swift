package import UIKit

/// Curls typed quotes the way Apple's keyboard does, unless the field asks for straight ones.
package nonisolated enum SmartQuotes {
  /// What the key should insert at the cursor. Anything but a straight quote is returned unchanged.
  @MainActor
  package static func typed(_ text: String, in proxy: any UITextDocumentProxy) -> String {
    guard text == "\"" || text == "'" else {
      return text
    }
    guard proxy.smartQuotesType != .no, (proxy.keyboardType ?? .default) == .default, !proxy.isPasswordField else {
      return text
    }
    return curled(text, after: proxy.documentContextBeforeInput)
  }

  /// A quote opens at the start of the text and after a space, bracket, dash
  /// or the other kind of opening quote. Anywhere else it closes.
  static func curled(_ text: String, after before: String?) -> String {
    let isDouble = text == "\""
    guard isDouble || text == "'" else {
      return text
    }
    let outer: Character = isDouble ? "‘" : "“"
    let opens = before?.last.map { $0.isWhitespace || $0 == outer || "([{<—–".contains($0) } ?? true
    if isDouble {
      return opens ? "“" : "”"
    }
    return opens ? "‘" : "’"
  }
}
