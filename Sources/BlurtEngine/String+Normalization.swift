import Foundation

extension Optional where Wrapped == String {
  /// The wrapped string trimmed of surrounding whitespace and newlines, or `nil`
  /// when it's absent or blank. The single definition of "usable text" shared by
  /// focus capture, the transcription context turns, and the key-term / key
  /// stores — so the trim-and-treat-blank-as-empty rule lives in one place.
  public func trimmedNonEmpty() -> String? {
    guard let trimmed = self?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty
    else {
      return nil
    }
    return trimmed
  }
}

extension String {
  /// Non-optional companion to `Optional.trimmedNonEmpty()`, so a plain `String`
  /// (API key, transcript) shares the same "usable text" rule without wrapping.
  public func trimmedNonEmpty() -> String? {
    Optional(self).trimmedNonEmpty()
  }

  /// The longest prefix of whole `Character`s whose UTF-8 encoding fits
  /// `maxUTF8Bytes` — the one truncation rule behind the custom style budget,
  /// shared by the Settings field and the engine-side trim
  /// (`CleanupInstruction.sendable(appending:)`).
  public func prefix(maxUTF8Bytes: Int) -> String {
    guard maxUTF8Bytes > 0 else {
      return ""
    }
    guard utf8.count > maxUTF8Bytes else {
      return self
    }
    let limit = utf8.index(startIndex, offsetBy: maxUTF8Bytes)
    if let end = limit.samePosition(in: self) {
      return String(self[..<end])
    }
    // The limit splits a character. Find its start from the nearer end:
    // usually the back when typing, the front on a large paste.
    let end =
      utf8.count - maxUTF8Bytes < maxUTF8Bytes
      ? indices.last { $0 < limit }
      : indices.prefix { $0 < limit }.last
    return String(self[..<(end ?? startIndex)])
  }
}

extension StringProtocol {
  /// How many whitespace-separated words the text holds — the engine's one
  /// definition of a word, for the Library's counts. A single
  /// pass over the scalars: no array of words, and no grapheme segmentation,
  /// on a transcript that can run to tens of thousands of words.
  var wordCount: Int {
    var count = 0
    var inWord = false
    for scalar in unicodeScalars {
      if scalar.properties.isWhitespace {
        inWord = false
      } else if !inWord {
        inWord = true
        count += 1
      }
    }
    return count
  }
}
