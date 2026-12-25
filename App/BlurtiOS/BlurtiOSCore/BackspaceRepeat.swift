package import UIKit

/// Only advance on live repeat ticks, so lifting or cancelling
/// the touch never leaves a separate timer deleting in the host.
package struct BackspaceRepeat {
  // Repeat waits one interval after the delay before the first tick.
  package static let interval = 0.05
  package static let delay = 0.5 - interval

  package let document: UUID
  private var characters = 20
  private var skipped = 0
  private var awaitingSentence = false
  package var hasRepeated: Bool { characters < 20 }

  package init(document: UUID) {
    self.document = document
  }

  /// Include one leading space. Punctuation and trailing spaces belong
  /// to the word on their left. An emoji counts as a word of its own.
  private static func wordLength(in before: String) -> Int {
    var text = before[...]
    while text.last == " " { text.removeLast() }
    guard let last = text.last, !last.isWhitespace else {
      return max(1, before.count - text.count)
    }
    if last.isSymbol {
      text.removeLast()
    } else {
      let start = text.lastIndex(where: \.isWhitespace).map { text.index(after: $0) } ?? text.startIndex
      let token = String(text[start...])
      var count = token.count
      let options: String.EnumerationOptions = [.byWords, .reverse, .substringNotRequired]
      token.enumerateSubstrings(in: token.startIndex..., options: options) { _, range, _, stop in
        count = token[range.lowerBound...].count
        stop = true
      }
      text.removeLast(count)
    }
    if text.last == " " { text.removeLast() }
    return before.count - text.count
  }

  /// After the initial press, iOS 26.4 repeats 20 single characters at
  /// 100 ms intervals, then two words every 350 ms.
  package mutating func tick(in proxy: any UITextDocumentProxy, delete: (Int) -> Void) -> Bool {
    if skipped > 0 {
      skipped -= 1
      guard awaitingSentence else {
        return false
      }
      awaitingSentence = false
      guard let before = proxy.documentContextBeforeInput, before.last?.isPunctuation == true,
        proxy.documentContextAfterInput == nil, proxy.safeDocumentIdentifier == document,
        !proxy.isPasswordField, proxy.selectedText?.isEmpty != false
      else {
        return false
      }
      delete(Self.wordLength(in: before))
      return true
    }
    if characters > 0 {
      characters -= 1
      skipped = 1
      delete(1)
      return true
    }
    skipped = 6
    guard !proxy.isPasswordField, proxy.selectedText?.isEmpty != false,
      let before = proxy.documentContextBeforeInput, before.last?.isNewline == false
    else {
      delete(1)
      return true
    }
    // A host may only expose the current sentence. Read again for the
    // second word, just as the system keyboard makes two separate edits.
    if deleteWord(before, in: proxy, delete: delete) {
      awaitingSentence = true
    } else if let next = proxy.documentContextBeforeInput, !next.isEmpty, next != before,
      next.last?.isNewline == false, proxy.selectedText?.isEmpty != false, proxy.safeDocumentIdentifier == document
    {
      deleteWord(next, in: proxy, delete: delete)
    }
    return true
  }

  @discardableResult
  private func deleteWord(_ before: String, in proxy: any UITextDocumentProxy, delete: (Int) -> Void) -> Bool {
    let count = Self.wordLength(in: before)
    delete(count)
    // At the start of a sentence the preceding space can be reported
    // separately, after removing the first word.
    guard count == before.count, !before.hasPrefix(" "),
      proxy.safeDocumentIdentifier == document, proxy.selectedText?.isEmpty != false
    else {
      return false
    }
    let left = proxy.documentContextBeforeInput
    if left == " " {
      delete(1)
    } else if left == nil, proxy.documentContextAfterInput == nil {
      // UIKit temporarily reports no text at this boundary. Removing
      // the space reveals the previous sentence on the next live tick.
      delete(1)
      return true
    }
    return false
  }
}
