// periphery:ignore - public for the iOS keyboard (App/BlurtiOS), which the Mac scan doesn't index.
/// The pure text rules for fitting a new dictation between existing words.
///
/// Shared by `KeyInjector` — the macOS clipboard paste — and by any host that
/// inserts text itself: an iPhone keyboard writing the transcript through
/// `insertText` faces exactly this decision, with `documentContextBeforeInput`
/// as the prior text. So it lives on its own type with no platform imports
/// rather than as `KeyInjector`'s extension (where it started; the tests moved
/// with it). `KeyInjector.resolveInsert` composes these two with the
/// window-identity decision, which stays beside the actor's state.
public enum InsertionSeparator: Sendable {
  /// Only the boundary survives the Mac's field read. The iPhone classifies
  /// it at insertion time, when the keyboard can see the live cursor.
  enum Following: Sendable {
    case unchanged
    case punctuation(Character)
    case word(needsSpace: Bool, lowercase: Bool)

    init(_ suffix: String?) {
      guard let suffix, let first = suffix.first else {
        self = .unchanged
        return
      }
      if ".,;:!?،؛؟。，；：！？、)]}".contains(first) {
        self = .punctuation(first)
        return
      }
      let next = suffix.first { !$0.isWhitespace || $0.isNewline }
      guard let next, next.isLetter || next.isNumber else {
        self = .unchanged
        return
      }
      self = .word(
        needsSpace: !first.isWhitespace && !isWrittenWithoutSpaces(first), lowercase: next.isLowercase
      )
    }

    /// Change only the incoming text. Never delete a character in the host.
    func fitting(_ text: String, replacing selection: String? = nil) -> String {
      guard let last = text.last else {
        return text
      }
      switch self {
      case .unchanged:
        return text

      case .punctuation(let mark):
        guard last == mark || last == "." || ("!?".contains(last) && ".,;:".contains(mark)) else {
          return text
        }
        if last != mark, text.dropLast().last == last {
          return text
        }
        return String(text.dropLast())

      case let .word(needsSpace, lowercase):
        // Replacing "before" in "meet before Monday" is still mid-sentence.
        // The selection may include the space after the word.
        let end = selection?.last { !$0.isWhitespace || $0.isNewline }
        let replacesWord = end?.isLetter == true || end?.isNumber == true
        // An isolated dictated word can arrive as a whole sentence, even
        // as a question ("Really?"). Keep initials, ellipses and emphatic runs.
        var result = text
        if (lowercase && ".!?".contains(last)) || (replacesWord && last == "."),
          let previous = text.dropLast().last,
          previous.isLowercase || previous.isNumber
            || (previous.isUppercase && text.dropLast(2).last?.isUppercase == true)
        {
          result.removeLast()
        }
        if needsSpace, !last.isWhitespace, !isWrittenWithoutSpaces(last), !endsInOpener(result) {
          result.append(" ")
        }
        return result
      }
    }
  }

  /// Characters that always open what follows them, so a dictation after one
  /// joins with no space: brackets, the typographic *opening* quotes and
  /// guillemet, Spanish inverted marks, and the mention and currency prefixes.
  /// Deliberately conservative — `/` and `-` are left out because
  /// `yes /` or `well -` can just as well want the space as not.
  private static let openers: Set<Character> = [
    "(",
    "[",
    "{",
    "\u{201C}",
    "\u{2018}",
    "\u{00AB}",
    "\u{00BF}",
    "\u{00A1}",
    "@",
    "$",
  ]

  /// Characters that open only at the start of a word — the start of the text
  /// or after whitespace. Straight quotes both open and close (`said "` opens,
  /// `said "hi"` closes), and `#` after a word is a suffix (`C#`, `F#`), not a
  /// hashtag.
  private static let wordStartOpeners: Set<Character> = ["\"", "'", "#"]

  /// Characters that close or punctuate what precedes them, so a dictation
  /// *starting* with one joins the prior text with no space: `say hello` + a
  /// dictated `.` pastes `say hello.`, not `say hello .`. Mirrors `openers` —
  /// the same bind, from the other side — and is conservative the same way:
  /// only characters that essentially never lead a new sentence or token.
  private static let closers: Set<Character> = [
    ".",
    ",",
    ";",
    ":",
    "!",
    "?",
    ")",
    "]",
    "}",
    "%",
    "،",
    "؛",
    "؟",
    "\u{201D}",
    "\u{2019}",
    "\u{00BB}",
    // The full-width closers Chinese and Japanese text punctuates with: 、。，．
    // ！？：；and the closing brackets and corner quotes.
    "\u{3001}",
    "\u{3002}",
    "\u{FF0C}",
    "\u{FF0E}",
    "\u{FF01}",
    "\u{FF1F}",
    "\u{FF1A}",
    "\u{FF1B}",
    "\u{FF09}",
    "\u{FF3D}",
    "\u{FF5D}",
    "\u{3009}",
    "\u{300B}",
    "\u{300D}",
    "\u{300F}",
    "\u{3011}",
    "\u{3015}",
  ]

  /// The scripts written without spaces between words: Chinese and Japanese
  /// (Han, kana) with their punctuation and full-width forms. Korean is left
  /// out — Hangul is written with spaces.
  private static let spacelessRanges: [ClosedRange<UInt32>] = [
    0x3000...0x303F,  // CJK symbols and punctuation: 、。「」
    0x3040...0x30FF,  // Hiragana and Katakana
    0x31F0...0x31FF,  // Katakana phonetic extensions
    0x3400...0x4DBF,  // CJK unified ideographs, extension A
    0x4E00...0x9FFF,  // CJK unified ideographs
    0xF900...0xFAFF,  // CJK compatibility ideographs
    0xFF00...0xFFEF,  // Half-width and full-width forms: ！？（）, half-width kana
    0x20000...0x3FFFF,  // CJK unified ideographs, extension B onward
  ]

  // periphery:ignore - the iPhone keyboard joins both sides at the live cursor.
  /// Fits a dictation to both sides of the live selection.
  public static func forInsertion(
    _ text: String, after prior: String?, before following: String?, replacing selection: String? = nil
  ) -> String {
    withLeadingSeparator(Following(following).fitting(text, replacing: selection), after: prior)
  }

  // periphery:ignore - public for the iOS keyboard (App/BlurtiOS), which the Mac scan doesn't index.
  /// Joins `text` to whatever precedes the caret with exactly one separating space,
  /// so consecutive dictations don't run together. Prepends a *leading* space only
  /// when there's preceding text (`priorText`) that doesn't already end in
  /// whitespace; leaves `text` untouched for an empty/unknown field or when the
  /// caret already follows whitespace.
  ///
  /// A leading separator beats a trailing one: a trailing space dangles at the end
  /// of a paste where many text engines trim or collapse it (so the next paste
  /// abuts the previous text), whereas a leading space lands *between* the two
  /// chunks where nothing strips it. `priorText` is nil for empty fields and for
  /// secure/Accessibility-opaque fields — there we can't tell what precedes the
  /// caret, so we add no separator rather than risk a stray leading space.
  ///
  /// Nor after an *opener* — a character that binds to the word typed after it
  /// (see `endsInOpener`): `Call me (` + "maybe" pastes `Call me (maybe`, not
  /// `Call me ( maybe`.
  ///
  /// Nor after Chinese or Japanese (see `isWrittenWithoutSpaces`): `你好` +
  /// "世界" pastes `你好世界`, and `です。` + "明日も" pastes `です。明日も`. Only the
  /// prior text's end decides this — an English sentence still takes its space
  /// before a dictated name in Han — while a dictation *starting* with
  /// full-width punctuation (`。`, `）`) is a closer like any other.
  public static func withLeadingSeparator(_ text: String, after priorText: String?) -> String {
    guard !text.isEmpty else {
      return text
    }
    guard let priorText, let last = priorText.last, !last.isWhitespace else {
      return text
    }
    guard let first = text.first, !first.isWhitespace else {
      return text
    }
    guard !closers.contains(first) else {
      return text
    }
    guard !endsInOpener(priorText) else {
      return text
    }
    guard !isWrittenWithoutSpaces(last) else {
      return text
    }
    return " " + text
  }

  /// Whether `character` is from a script written without spaces between words
  /// (`spacelessRanges`), so the next dictation joins it with none.
  static func isWrittenWithoutSpaces(_ character: Character) -> Bool {
    guard let scalar = character.unicodeScalars.first else {
      return false  // mutate-ok: unreachable; every Character holds at least one scalar
    }
    return spacelessRanges.contains { $0.contains(scalar.value) }
  }

  /// Whether `priorText` ends in a character the next word should abut.
  static func endsInOpener(_ priorText: String) -> Bool {
    guard let last = priorText.last else {
      return false
    }
    if openers.contains(last) {
      return true
    }
    guard wordStartOpeners.contains(last) else {
      return false
    }
    return priorText.dropLast().last?.isWhitespace ?? true
  }

  /// Chooses what text the separator decision should treat as preceding the
  /// caret. AX-read `priorText` is authoritative whenever we have it. When it's
  /// nil — the field is empty *or* Accessibility-opaque (Electron/Monaco, e.g. VS
  /// Code — or a browser tab like Google Docs, whose canvas-rendered body is just
  /// as opaque) — we can't tell those apart from AX alone, so we fall back to the
  /// text we last pasted, but only when this dictation targets the *same window*
  /// as last time (see `KeyInjector.WindowIdentity`): that's the in-progress-run
  /// case where our own paste is what now sits before the caret. This is
  /// deliberately app-agnostic rather than an allowlist of "known opaque
  /// editors": a window match is a reasonable proxy for "still the same document"
  /// across *any* app, opaque or not, whereas a shared process id alone isn't
  /// (one browser process hosts many unrelated tabs/documents). Otherwise (a
  /// different window or nothing pasted yet) we return nil rather than risk a
  /// stray leading space into what may be a genuinely fresh field.
  static func basis(priorText: String?, lastInserted: String?, sameWindow: Bool) -> String? {
    if priorText != nil {
      return priorText
    }
    return sameWindow ? lastInserted : nil
  }
}
