package import Foundation
package import UIKit

/// Pure auto-capitalization and double-space period rules matching Apple's iOS keyboard.
package nonisolated enum KeyboardAutoCase {
  /// Snapshot of the host field's text and selection, used to detect external
  /// edits or cursor moves without overwriting a manual Shift tap on async echoes.
  package struct ContextSnapshot: Equatable, Sendable {
    package let document: UUID?
    package let before: String?
    package let after: String?
    package let selected: String?
    package let hasText: Bool

    @MainActor
    package init(proxy: any UITextDocumentProxy) {
      document = proxy.safeDocumentIdentifier
      before = proxy.documentContextBeforeInput
      after = proxy.documentContextAfterInput
      selected = proxy.selectedText
      hasText = proxy.hasText
    }

    package static func == (lhs: Self, rhs: Self) -> Bool {
      lhs.document == rhs.document
        && lhs.before == rhs.before
        && lhs.after == rhs.after
        && lhs.selected == rhs.selected
        && lhs.hasText == rhs.hasText
    }
  }

  private static let nonSentenceAbbreviations: Set<String> = [
    "e.g.", "i.e.", "vs.", "etc.", "approx.", "fig.", "no.", "nos.", "vol.", "pp.", "ed.", "est.",
    "dept.", "inc.", "corp.", "ltd.", "co.", "ave.", "blvd.", "rd.", "apt.", "min.", "max.", "misc.",
    "ref.", "tel.", "ext.",
  ]

  /// Determine the preferred alphabetic shift state from the host text proxy's
  /// `autocapitalizationType` and text before the cursor.
  @MainActor
  package static func preferredCase(for proxy: any UITextDocumentProxy) -> KeyboardCase {
    switch proxy.autocapitalizationType ?? .sentences {
    case .none:
      return .lowercased

    case .allCharacters:
      return .capsLocked

    case .words:
      guard let before = proxy.documentContextBeforeInput, let last = before.last else {
        return .uppercased
      }
      return last.isWhitespace || last.isNewline || "\"“'‘’([{/".contains(last) ? .uppercased : .lowercased

    case .sentences:
      return startsSentence(before: proxy.documentContextBeforeInput) ? .uppercased : .lowercased

    @unknown default:
      return .lowercased
    }
  }

  /// True when the cursor is at the beginning of a field, after a newline,
  /// after sentence-ending punctuation (`.`, `!`, `?`, optionally followed by
  /// closing quotes) and spaces, or right after opening quotes/brackets at any
  /// of those sentence starts.
  package static func startsSentence(before: String?) -> Bool {
    guard let before, !before.isEmpty else {
      return true
    }
    var slice = before[...]
    // Opening quotes or brackets at a sentence start preserve capitalization
    // (`“Hello`, `(Hello`, `Hi. “Hello`), while mid-sentence (`said “hello`) stays lowercase.
    while let last = slice.last, "\"“'‘([".contains(last) {
      slice.removeLast()
    }
    if slice.isEmpty || slice.last?.isNewline == true {
      return true
    }
    var sawSpace = false
    while let last = slice.last, last == " " || last == "\t" {
      sawSpace = true
      slice.removeLast()
    }
    guard sawSpace else {
      return false
    }
    // Indentation on a new line must not turn off sentence capitalization.
    if slice.last?.isNewline == true {
      return true
    }
    // Closing quotes after sentence-ending punctuation still end the sentence (`Hi.” Next`).
    while let last = slice.last, "\"”'’".contains(last) {
      slice.removeLast()
    }
    guard let punctuation = slice.last else {
      return true
    }
    if punctuation == "." {
      let tokenStart =
        slice.lastIndex { $0.isWhitespace || $0.isNewline }
        .map { slice.index(after: $0) } ?? slice.startIndex
      let token = slice[tokenStart...].drop { "\"“'‘([".contains($0) }.lowercased()
      return !nonSentenceAbbreviations.contains(token)
    }
    return punctuation == "!" || punctuation == "?"
  }

  /// True when a rapid second tap of Space should replace the trailing space with `". "`.
  @MainActor
  package static func shouldInsertPeriodOnDoubleSpace(in proxy: any UITextDocumentProxy) -> Bool {
    guard !proxy.isPasswordField, proxy.selectedText?.isEmpty != false,
      proxy.keyboardType != .URL, proxy.keyboardType != .emailAddress,
      let before = proxy.documentContextBeforeInput, before.last == " ", let previous = before.dropLast().last
    else {
      return false
    }
    return previous.isLetter || previous.isNumber || ")]}\"”'’%…—".contains(previous)
      || previous.unicodeScalars.contains { $0.properties.isEmojiPresentation || $0 == "\u{FE0F}" }
  }
}
