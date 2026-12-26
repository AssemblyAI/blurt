package import UIKit

/// Pure auto-capitalization and double-space period rules matching Apple's iOS keyboard.
package nonisolated enum KeyboardAutoCase {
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
      guard let before = proxy.documentContextBeforeInput, !before.isEmpty else {
        return .uppercased
      }
      return before.last?.isWhitespace == true || before.last?.isNewline == true ? .uppercased : .lowercased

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
    return punctuation == "." || punctuation == "!" || punctuation == "?"
  }

  /// True when a rapid second tap of Space should replace the trailing space with `". "`.
  @MainActor
  package static func shouldInsertPeriodOnDoubleSpace(in proxy: any UITextDocumentProxy) -> Bool {
    proxy.selectedText?.isEmpty != false && shouldInsertPeriodOnDoubleSpace(before: proxy.documentContextBeforeInput)
  }

  /// True when a rapid second tap of Space should replace the trailing space with `". "`.
  package static func shouldInsertPeriodOnDoubleSpace(before: String?) -> Bool {
    guard let before, before.count >= 2, before.last == " " else {
      return false
    }
    let previous = before[before.index(before.endIndex, offsetBy: -2)]
    return previous.isLetter || previous.isNumber || previous == ")" || previous == "\"" || previous == "”"
  }
}
