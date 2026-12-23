// The half of `FocusCapture` that decides things *without* making an
// Accessibility call, split out of `FocusCapture.swift` to stay within the lint
// file-length budget — cut on the seam the section was already marked with, since
// "no AX I/O" is exactly what makes these unit-testable in isolation while
// `captureFieldContext` and the attribute reads beside it need a live
// `AXUIElement` in a trusted process. The AX-touching editability probes live in
// `FocusCapture+Editability.swift`.
//
// Deliberately importless: this is all Swift stdlib (String/Unicode.Scalar), so
// even `Foundation` would be an unused import.

/// The press-time focus capture. The Accessibility-backed reads live in
/// `FocusCapture.swift` and `FocusCapture+Editability.swift`, which exist on
/// macOS only; the decisions that need no Accessibility call (this file) build
/// on every platform, which is why the type itself is declared here rather than
/// beside the reads.
enum FocusCapture {}

extension FocusCapture {
  /// What an Accessibility read of the selection found.
  enum SelectionRead: Equatable {
    case text(String)
    /// A readable focused element with no selection (a bare caret), or a secure
    /// field. A definite answer: the press should dictate.
    case noSelection
    /// AX can't say what is selected: no focused element could be reached, or
    /// the one it reached answers neither a selected range's text nor
    /// `kAXSelectedText`. Electron apps such as Claude.app answer the
    /// system-wide focus query with `cannotComplete`; once a voice command has
    /// set `AXManualAccessibility` they answer it with a web area instead, which
    /// still exposes no selected text (nor do Sublime Text and Zed). Only an
    /// element that could hide a text selection reads this way
    /// (`selectionRead`), and only here may the caller fall back to copying
    /// (`SelectionCopy`).
    case unreadable
  }

  /// The AX role password inputs report. `captureFieldContext` never reads the
  /// prior/selected text of a field with this role into the STT request, so a
  /// typed password can't leak. Independent of editability: the same role is in
  /// `editableRoles`, so a password field still *receives* the paste.
  static let secureFieldRole = "AXSecureTextField"

  /// Look past up to two spaces without reading the rest of the field.
  private static let lookahead = 3

  /// AX roles whose element can hold a text selection without exposing it: text
  /// controls, a web area (Electron, a browser's lazy tree), a generic group (a
  /// `contenteditable` composer), and the bare window a custom-drawn editor
  /// (Sublime Text, Zed) reports as focused.
  static let selectionHidingRoles: Set<String> = [
    "AXTextField", "AXTextArea", "AXComboBox", "AXSearchField", "AXWebArea", "AXGroup", "AXWindow",
  ]

  /// The whole password-redaction decision `captureFieldContext` acts on: may this
  /// focused element's contents be read into the STT request at all?
  ///
  /// Fails **closed** on an unreadable role (an AX timeout against a busy app, a
  /// non-string value from a buggy one): we can't prove the field isn't secure, so
  /// treat it as secure. The cost of failing closed is losing priming for an
  /// already-degraded app; the cost of failing open is a password in an outbound
  /// API request — and, with developer mode on, in `dictations.jsonl`.
  ///
  /// This lives here, whole, rather than as `role == nil || isSecureField(…)` at
  /// the call site: `captureFieldContext` needs a live `AXUIElement`, so a decision
  /// made inline there is covered by no test, and `isSecureField(role: nil,
  /// subrole: nil)` is deliberately `false` — a test pins that. Splitting the
  /// verdict across a tested half and an untested half is how a fail-closed guard
  /// gets "simplified" away with the suite still green.
  static func mustRedactContents(role: String?, subrole: String?) -> Bool {
    role == nil || isSecureField(role: role, subrole: subrole)
  }

  /// Whether an element's role/subrole *identify* it as a secure field. Note this
  /// answers only that narrower question — `mustRedactContents` is the guard
  /// `captureFieldContext` uses, because an unreadable role must redact too.
  static func isSecureField(role: String?, subrole: String?) -> Bool {
    // AppKit ships both NSAccessibilitySecureTextFieldRole and
    // NSAccessibilitySecureTextFieldSubrole (both the same string), and an element
    // may report a generic `AXTextField` role while expressing secure-ness only
    // through its subrole — browser password inputs and custom secure fields are
    // the population that does this. Checking role alone misses them entirely.
    role == secureFieldRole || subrole == secureFieldRole
  }

  /// A selection exactly as highlighted, whitespace at its edges included, up to
  /// `maxChars` characters — or nil when what's left holds nothing visible.
  /// Untrimmed because Rewrite Selection pastes over the whole highlight: a line
  /// triple-clicked with its line break must come back with one
  /// (`SelectionEdges`). Readers that want just the words trim it themselves.
  static func selectionText(_ text: String?, maxChars: Int) -> String? {
    let clipped = clip(text, to: maxChars)
    return visibleTextOrNil(clipped.trimmedNonEmpty()) == nil ? nil : clipped
  }

  /// How `captureSelectedText` reads what the focused element answered for its
  /// selection, once a bare caret has been ruled out. `raw` nil means the element
  /// answered nothing at all. On an element that could hide a text selection
  /// (`selectionHidingRoles`, or no role at all) that is an unreadable one, so
  /// the copy fallback gets its chance (#342). On any other — Finder's file
  /// list, an outline, a button — it is a definite "no selection": a ⌘C there
  /// would copy the selected item, a file's name read aloud in place of a
  /// dictation. A read that holds nothing visible is a definite "no selection"
  /// too. `role` is a closure so the hot path, an answered read, never pays its
  /// Accessibility round trip.
  static func selectionRead(
    _ raw: String?, role: @autoclosure () -> String?, maxChars: Int
  ) -> SelectionRead {
    guard let raw else {
      guard let reported = role() else {
        return .unreadable
      }
      return selectionHidingRoles.contains(reported) ? .unreadable : .noSelection
    }
    return selectionText(raw, maxChars: maxChars).map(SelectionRead.text) ?? .noSelection
  }

  /// Collapses an AX text read that carries no *visible* content to `nil`.
  ///
  /// Google Docs (and some other web editors) expose the text before the caret as
  /// a lone U+200B ZERO WIDTH SPACE — invisible, not real content, yet crucially
  /// *not* `Character.isWhitespace`. Left as-is, `InsertionSeparator.withLeadingSeparator`
  /// reads it as substantive preceding text that doesn't end in whitespace and
  /// prepends a stray separator space on every dictation. Treating an
  /// entirely-invisible read as "nothing readable here" (`nil`) instead routes the
  /// field into the same-window separator fallback like any other
  /// Accessibility-opaque editor (see `InsertionSeparator.basis`).
  ///
  /// "Invisible" means every scalar is a default-ignorable code point (zero-width
  /// spaces, joiners, bidi marks, BOM, …). Regular whitespace (space/tab/newline)
  /// is deliberately preserved: a caret that already follows real whitespace must
  /// stay non-`nil` so the separator logic adds no extra space.
  static func visibleTextOrNil(_ text: String?) -> String? {
    guard let text else {
      return nil
    }
    let hasVisible = text.contains { character in
      !character.unicodeScalars.allSatisfy(\.properties.isDefaultIgnorableCodePoint)
    }
    return hasVisible ? text : nil
  }

  /// Picks the most descriptive field label in priority order
  /// (placeholder → description → title → role description), skipping blanks.
  /// Placeholder/description tend to be the most meaningful; role description
  /// ("text entry area") is the generic last resort.
  ///
  /// The candidates are `@autoclosure`s so each is read only if the ones before it
  /// came back blank. `fieldLabel` passes AX attribute reads, and every one is a
  /// synchronous cross-process round trip bounded by
  /// `axMessagingTimeoutSeconds` — evaluated eagerly, a first-match-wins choice
  /// cost four timeouts against an unresponsive app where one would do, inside a
  /// capture whose whole design point is bounded cost. Call sites are unchanged:
  /// an autoclosure wraps the argument expression for them.
  static func selectLabel(
    placeholder: @autoclosure () -> String?,
    description: @autoclosure () -> String?,
    title: @autoclosure () -> String?,
    roleDescription: @autoclosure () -> String?
  ) -> String? {
    if let value = placeholder().trimmedNonEmpty() {
      return value
    }
    if let value = description().trimmedNonEmpty() {
      return value
    }
    if let value = title().trimmedNonEmpty() {
      return value
    }
    return roleDescription().trimmedNonEmpty()
  }

  /// AX ranges use UTF-16 offsets. Leave room for the lookahead.
  static func selectionEnd(location: Int, length: Int) -> Int? {
    guard location >= 0, length >= 0, location <= Int.max - lookahead - length else {
      return nil
    }
    return location + length
  }

  static func followingBoundary(full: String, end: Int?) -> InsertionSeparator.Following {
    guard let end, end >= 0,
      let offset = full.utf16.index(full.utf16.startIndex, offsetBy: end, limitedBy: full.utf16.endIndex),
      let index = offset.samePosition(in: full)
    else {
      return .unchanged
    }
    return .init(String(full[index...].prefix(lookahead)))
  }

  /// Extend the AX range only while it contains horizontal whitespace.
  static func followingBoundary(read: (Int) -> String?) -> InsertionSeparator.Following {
    for length in 1...lookahead {
      guard let slice = read(length), let last = slice.last else { break }
      if !last.isWhitespace || last.isNewline {
        return .init(slice)
      }
    }
    return .unchanged
  }

  /// Fast path when the remaining UTF-16 character count after the selection is
  /// known from `kAXNumberOfCharactersAttribute`: skips the IPC entirely at the
  /// end of the field (`available == 0`), and otherwise reads the clamped
  /// lookahead window in one call instead of up to `lookahead` calls.
  static func followingBoundary(available: Int?, read: (Int) -> String?) -> InsertionSeparator.Following {
    guard let available else {
      return followingBoundary(read: read)
    }
    guard available > 0 else {
      return .unchanged
    }
    if let slice = read(min(lookahead, available)) {
      return .init(slice)
    }
    return followingBoundary(read: read)
  }

  /// The up-to-`maxChars` slice of `full` ending at `caret`. `caret` is a
  /// **UTF-16 offset** (the domain AX selected-text ranges use — see
  /// `caretLocation`), so it is resolved through the UTF-16 view rather than
  /// counted in `Character`s, which diverge as soon as the text holds emoji or
  /// other surrogate pairs. A caret that lands inside a character — between a
  /// letter and its combining accent, or inside an emoji sequence — is rounded
  /// down to that character's start: the text after the caret is never prior
  /// text. A caret outside the string falls back to the tail of the whole value.
  /// Returns `nil` when the resulting slice is empty.
  static func priorSlice(full: String, caret: Int, maxChars: Int) -> String? {
    guard !full.isEmpty else {
      return nil
    }
    let upto: Substring
    if caret >= 0,
      caret <= full.utf16.count,  // mutate-ok: a caret at the very end takes the whole string by either branch
      let offset = full.utf16.index(full.utf16.startIndex, offsetBy: caret, limitedBy: full.utf16.endIndex)
    {
      let index =
        offset.samePosition(in: full)
        ?? full.indices.last { $0 < offset }  // mutate-ok: offset is mid-character here; no character starts at it
        ?? full.startIndex
      upto = full[..<index]
    } else {
      upto = full[...]
    }
    let clipped = String(upto.suffix(maxChars))
    return clipped.isEmpty ? nil : clipped
  }

  /// Caps `text` at `maxChars` characters (used to bound window titles / labels
  /// so an oddly long one can't dominate the context budget).
  static func clip(_ text: String?, to maxChars: Int) -> String? {
    guard let text, text.count > maxChars else {  // mutate-ok: at exactly maxChars the prefix is the whole text
      return text
    }
    return String(text.prefix(maxChars))
  }
}
