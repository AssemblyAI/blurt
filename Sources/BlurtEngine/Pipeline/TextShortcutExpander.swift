import Foundation
import Synchronization

/// Replaces each spoken shortcut trigger in a finished transcript with its
/// expansion — "my handle is personal GitHub" → "my handle is
/// https://github.com/…". Pure and local: it runs on the text the dictation API
/// returned, between the response and the insertion.
///
/// Matching is forgiving about what the transcription and the cleanup rewrite
/// do to a phrase, and strict about where it starts and ends:
///
/// - **Case-insensitive**, since the rewrite capitalizes freely ("Personal
///   email").
/// - **Separators between words are loose**: any run of characters that
///   aren't letters or digits, or none at all — so "link tree" also matches
///   "Linktree", "cal.com" matches "Cal com", and "mom's address" matches
///   "Mom’s address". Only letters and digits in the trigger are significant,
///   which is exactly what `TextShortcut.matchKey` identifies a trigger by.
/// - **Never across a sentence or clause break**: sentence punctuation
///   (`.,!?;:`) followed by whitespace ends the run — closing quotes or brackets
///   between the two included — so "work email" leaves "my work. Email me" and
///   `my work." Email me` alone while "cal.com" still matches. A line break, an
///   ellipsis, an em dash, or a full stop or comma of a script that puts no
///   space after one (。、) ends it wherever it sits.
/// - **Whole words**: a trigger never matches inside a longer word, so
///   "personal email" leaves "impersonal emails" alone.
///
/// One pass over the text, longest trigger first, so an expansion is never
/// itself re-expanded and "personal email work" wins over "personal email".
public enum TextShortcutExpander: Sendable {
  /// The two regexes `expand` runs, built for one shortcut list. Up to
  /// `TextShortcutStore.shortcutLimit` alternations each, so compiling them is
  /// the expensive part of a paste — and the list changes only when the user
  /// edits it.
  ///
  /// `@unchecked Sendable` for `NSRegularExpression`, which is immutable once
  /// built and documented safe to match with from any thread.
  private struct Compiled: @unchecked Sendable {
    /// The list these were built for — the cache's key.
    let shortcuts: [TextShortcut]

    /// The matchable shortcuts, longest trigger first: group i+1 of each
    /// regex's alternation is `ordered[i]`.
    let ordered: [TextShortcut]

    /// A trigger standing alone in the text, closing punctuation aside.
    let lone: NSRegularExpression?

    /// A trigger anywhere in the text, as whole words.
    let inline: NSRegularExpression?

    init(_ shortcuts: [TextShortcut]) {
      self.shortcuts = shortcuts
      // Longest first, so a trigger that extends another claims the text before
      // its prefix can. Length is the trigger's letters and digits — what it
      // matches — not its pattern's, which grows with every separator, so
      // "a.s.a.p." would otherwise outrank "asap reply".
      // The length is computed once per shortcut, not once per comparison.
      let keyed = shortcuts.compactMap { shortcut in
        pattern(for: shortcut.trigger).map { (shortcut, $0, TextShortcut.matchKey(for: shortcut.trigger).count) }
      }
      let sorted = keyed.sorted { $0.2 > $1.2 }
      ordered = sorted.map(\.0)
      guard !sorted.isEmpty else {
        lone = nil
        inline = nil
        return
      }
      let alternation = sorted.map { "(\($0.1))" }.joined(separator: "|")
      lone = regex("^(\\s*)(?:\(alternation))[\(sentencePunctuation)]*(\\s*)$")
      inline = regex("(?<![\(wordClass)])(?:\(alternation))(?![\(wordClass)])")
    }
  }

  /// The last list `expand` compiled for, so a run of dictations against an
  /// unchanged list compiles once. A `Mutex` because the session's actor and
  /// tests call `expand` from any thread.
  private static let cache = Mutex<Compiled?>(nil)

  /// What counts as part of a word — the regex spelling of
  /// `CharacterSet.alphanumerics` (letters, marks, digits), which `words(in:)`
  /// splits on.
  private static let wordClass = "\\p{L}\\p{M}\\p{N}"

  /// Sentence punctuation: a break when whitespace follows it, and what the
  /// cleanup rewrite adds to a lone phrase ("Personal email.").
  private static let sentencePunctuation = ".,!?;:"

  /// What ends a run wherever it sits: a line break, an ellipsis, an em dash,
  /// and the sentence and clause marks of scripts that put no space after them
  /// (Chinese and Japanese 、。，！？；：, Arabic ، ؟, Devanagari ।). ICU escapes.
  private static let hardBreaks =
    "\\n\\r\\u2028\\u2029\\u2026\\u2014"
    + "\\u3001\\u3002\\uFF0C\\uFF01\\uFF1F\\uFF1B\\uFF1A\\u060C\\u061F\\u0964"

  /// What may close a sentence between its mark and the whitespace that makes
  /// it a break: `work." Email`, `work.) Email`. ICU escapes, for a character class.
  private static let closingMarks = "\"'\\u2019\\u201D)\\]}\\u00BB\\u300D\\u300F\\uFF09"

  /// What may sit between two of a trigger's words: any run of non-word
  /// characters, except a hard break, and except sentence punctuation before
  /// whitespace (closing marks aside), which is a break in the speech rather
  /// than part of a name.
  private static let separatorRun =
    "(?:[^\(wordClass)\(sentencePunctuation)\(hardBreaks)]"
    + "|[\(sentencePunctuation)](?![\(closingMarks)]*+\\s))*+"

  /// The fewest characters of an expansion's tail that `redactingExpansions`
  /// treats as a clipped copy at the very start of `text`. Below this an overlap
  /// is as likely to be coincidence — a shared "com" or "." — as a clip.
  private static let minimumClippedOverlap = 4

  /// Expand the user’s spoken shortcuts locally after transcription.
  public static func expand(_ text: String, using shortcuts: [TextShortcut]) -> String {
    let triggers = compiled(for: shortcuts)
    let ordered = triggers.ordered
    guard !ordered.isEmpty else {
      return text
    }

    // A trigger standing alone — surrounding whitespace and closing punctuation
    // aside — becomes exactly its expansion: a trailing period glued to an
    // address or URL is never what someone dictating a snippet on its own
    // wanted. The whitespace is kept so an insertion's separator logic sees the same
    // shape.
    // Normalize to NFC so NFD transcripts match NFC triggers (and vice versa)
    // under ICU `NSRegularExpression`, which compares code units literally.
    let target = text.precomposedStringWithCanonicalMapping
    // `NSString` because every cut below is by an `NSRegularExpression` match's
    // `NSRange`, which `String` can only take after a fallible `Range` conversion.
    // swiftlint:disable:next legacy_objc_type
    let source = target as NSString
    let whole = NSRange(location: 0, length: source.length)
    if let lone = triggers.lone?.firstMatch(in: target, range: whole),
      let index = shortcutIndex(in: lone, groupOffset: 2, count: ordered.count)
    {
      return source.substring(with: lone.range(at: 1)) + ordered[index].expansion
        + source.substring(with: lone.range(at: ordered.count + 2))
    }

    guard let inline = triggers.inline else {
      return text
    }
    let matches = inline.matches(in: target, range: whole)
    guard !matches.isEmpty else {
      return text
    }
    var result = ""
    var cursor = 0
    for match in matches {
      guard let index = shortcutIndex(in: match, groupOffset: 1, count: ordered.count) else {
        continue
      }
      result += source.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
      result += ordered[index].expansion
      cursor = match.range.location + match.range.length
    }
    result += source.substring(from: cursor)
    return result
  }

  /// The trigger's letter/digit runs — the only part of it the matcher reads.
  /// Normalized to NFC so NFD triggers share `matchKey` and regex patterns with
  /// precomposed Unicode transcripts, while preserving combining marks (`\p{M}`).
  static func words(in trigger: String) -> [String] {
    trigger.precomposedStringWithCanonicalMapping
      .split { !isWordCharacter($0) }
      .map(String.init)
  }

  /// `text` with every expansion in it put back to its trigger — the inverse of
  /// `expand`, for the text before the caret sent as `stt_prompt`. After a
  /// shortcut is inserted the field *holds* the saved replacement, and the next
  /// press reads it back; this keeps it local.
  ///
  /// Literal and case-sensitive, since the field holds exactly what was inserted.
  /// Whole words only, like `expand`: an expansion that begins or ends with a
  /// letter or digit never matches inside a longer word, so a short one ("ok")
  /// leaves "booked" alone instead of garbling the prompt it is scrubbing.
  /// Longest expansion first, so one that contains another is caught whole. The
  /// capture reads only the last few hundred characters, so a long expansion can
  /// arrive with its head cut off: a tail of one (at least
  /// `minimumClippedOverlap` long, and ending a word) at the very start of
  /// `text` counts too.
  /// Replaced with the trigger rather than nothing, so the prompt still reads as
  /// the continuous passage it is.
  package static func redactingExpansions(in text: String, using shortcuts: [TextShortcut]) -> String {
    var result = text
    // Lengths measured once per shortcut, not once per comparison. The regex
    // is compiled only when the expansion occurs literally (UTF-16, as the
    // regex matches): no literal hit, no whole-word one.
    let measured = shortcuts.map { ($0, $0.expansion.count) }
    for (shortcut, length) in measured.sorted(by: { $0.1 > $1.1 }) {
      let expansion = shortcut.expansion
      if result.contains(expansion) {
        result = replaceWholeWord(expansion, with: shortcut.trigger, in: result)
      }
      if let clip = clippedTail(of: expansion, length: length, atStartOf: result) {
        result = shortcut.trigger + result.dropFirst(clip)
      }
    }
    return result
  }

  /// The compiled regexes for `shortcuts`, from the cache when the list is the
  /// one compiled last.
  private static func compiled(for shortcuts: [TextShortcut]) -> Compiled {
    if let hit = cache.withLock({ $0 }), hit.shortcuts == shortcuts {
      return hit
    }
    let fresh = Compiled(shortcuts)
    cache.withLock { $0 = fresh }
    return fresh
  }

  /// How many `Character`s long the longest tail of `expansion` (`length`
  /// characters) is that `text` starts with — at least `minimumClippedOverlap`,
  /// shorter than the whole expansion, and not ending mid-word — or nil.
  ///
  /// A tail can only match where its first character is `text`'s first, so
  /// only those lengths are compared, character by character, against a copy
  /// of `text`'s head — rather than building every tail and comparing each.
  private static func clippedTail(of expansion: String, length: Int, atStartOf text: String) -> Int? {
    guard let first = text.first else {
      return nil
    }
    // No clip longer than `text` can be its prefix, so start there. One
    // character past the longest is kept, to see what follows a clip.
    let longest = min(length - 1, text.count)
    let tail = Array(expansion)
    let head = Array(text.prefix(longest + 1))
    let endsInWord = isWordCharacter(tail.last)
    for count in stride(from: longest, through: minimumClippedOverlap, by: -1) where tail[length - count] == first {
      let next = count < head.count ? head[count] : nil
      if tail[(length - count)...].elementsEqual(head[..<count]), !(endsInWord && isWordCharacter(next)) {
        return count
      }
    }
    return nil
  }

  /// Replaces every literal occurrence of `literal` in `text` that isn't
  /// adjacent to a word character on sides where `literal` itself begins or ends
  /// with one — so an address glued to punctuation ("(me@example.com).") still
  /// matches while "ok" leaves "booked" alone.
  private static func replaceWholeWord(_ literal: String, with replacement: String, in text: String) -> String {
    guard !literal.isEmpty else {
      return text
    }
    let checkHead = isWordCharacter(literal.first)
    let checkTail = isWordCharacter(literal.last)
    var output = ""
    var cursor = text.startIndex
    while let range = text.range(of: literal, options: .literal, range: cursor..<text.endIndex) {
      let headBlocked =
        checkHead && range.lowerBound > text.startIndex
        && isWordCharacter(text[text.index(before: range.lowerBound)])
      let tailBlocked = checkTail && range.upperBound < text.endIndex && isWordCharacter(text[range.upperBound])
      if !headBlocked, !tailBlocked {
        output += text[cursor..<range.lowerBound]
        output += replacement
        cursor = range.upperBound
      } else {
        let next = text.index(after: range.lowerBound)
        output += text[cursor..<next]
        cursor = next
      }
    }
    output += text[cursor...]
    return output
  }

  /// Whether `character` is part of a word in `wordClass`'s sense (`\p{L}\p{M}\p{N}`).
  private static func isWordCharacter(_ character: Character?) -> Bool {
    guard let character else {
      return false
    }
    return character.isLetter || character.isNumber
      || character.unicodeScalars.allSatisfy { scalar in
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark:
          true

        default:
          false
        }
      }
  }

  /// The regex body for one trigger: its letter/digit runs, escaped, joined by
  /// an optional run of separators. `nil` for a trigger with no letters or
  /// digits, which could only ever match punctuation.
  private static func pattern(for trigger: String) -> String? {
    let words = words(in: trigger)
    guard !words.isEmpty else {
      return nil
    }
    return words.map(NSRegularExpression.escapedPattern(for:)).joined(separator: separatorRun)
  }

  /// Which of the `count` trigger groups, numbered from `groupOffset`, took
  /// part in `match` — exactly one does.
  private static func shortcutIndex(
    in match: NSTextCheckingResult, groupOffset: Int, count: Int
  ) -> Int? {
    (0..<count).first { match.range(at: $0 + groupOffset).location != NSNotFound }  // mutate-ok: one branch matches
  }

  private static func regex(_ pattern: String) -> NSRegularExpression? {
    try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
  }
}
