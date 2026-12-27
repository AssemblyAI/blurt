#if os(macOS)
  import AppKit
  import ApplicationServices

  // The Accessibility-backed half of the press-time focus capture. `FocusCapture`
  // itself, `CapturedFocus` and `FocusedFieldContext` are declared in
  // `FocusCapture+Pure.swift`, `CapturedFocus.swift` and `FocusedFieldContext.swift`,
  // which build on every platform; this file is macOS only.
  extension FocusCapture {
    /// The focused element as both captures read it (`focusedElementForReading`).
    private struct ReadableFocus {
      let element: AXUIElement
      /// Its role, read once for the password-field guard and handed on, so
      /// `captureSelectedText` needn't read it a second time.
      let role: String?
      /// Whether its contents must stay unread (`mustRedactContents`).
      let isSecure: Bool
    }

    /// Cap on each cross-process AX round trip this process makes. An unresponsive
    /// frontmost app costs a read this long, not the ~6 s system default; the
    /// context capture is best-effort priming, so partial answers beat waiting.
    private static let axMessagingTimeoutSeconds: Float = 1

    /// Non-sensitive attributes read in a single `AXUIElementCopyMultipleAttributeValues`
    /// round trip on press (`captureFieldContext`). Deliberately omits
    /// `kAXValueAttribute` and `kAXSelectedTextAttribute` so a secure field's
    /// contents are never requested.
    private static let fieldContextAttributes: [String] = [
      kAXRoleAttribute,
      kAXSubroleAttribute,
      kAXSelectedTextRangeAttribute,
      kAXNumberOfCharactersAttribute,
      kAXWindowAttribute,
      kAXPlaceholderValueAttribute,
      kAXDescriptionAttribute,
      kAXTitleAttribute,
      kAXRoleDescriptionAttribute,
    ]

    /// Role + subrole fetched together for the password-field guard.
    private static let securityAttributes: [String] = [
      kAXRoleAttribute,
      kAXSubroleAttribute,
    ]

    /// The most text read before the cursor, and of the selection.
    nonisolated private static let maxFieldChars = 320

    @MainActor
    static func captureFrontmost() -> CapturedFocus? {
      guard let app = NSWorkspace.shared.frontmostApplication else {
        return nil
      }
      return CapturedFocus(
        pid: app.processIdentifier,
        processName: app.localizedName
      )
    }

    /// Reads window title, field label, and up to `maxFieldChars` of text before
    /// the cursor from the focused UI element in a single Accessibility traversal.
    ///
    /// Returns `.unreachable` whenever no focused element can be read — the
    /// process lacks Accessibility trust, or the app answers the focus query with
    /// nothing (Electron apps commonly do). Not `.empty`: that describes an
    /// ordinary field with nothing in it, and here there is no telling whether
    /// the field is a password input, so the dictation must not be replayed as
    /// later request context (`FocusedFieldContext.security`). Each field
    /// is independently best-effort. Requires the same Accessibility permission
    /// the app already holds for paste injection, so it adds no new prompt.
    ///
    /// Secure text fields (password inputs) are detected by role **or** subrole and
    /// never have their contents read. This guard is what keeps a typed password out
    /// of the developer-mode log and — since the text before the cursor is sent as
    /// the request's contextual prompt (`STTPrompt`) — off the wire
    /// entirely. The check
    /// fails closed: an unreadable role is treated as secure, since it can't be
    /// shown not to be.
    ///
    /// Deliberately `nonisolated`: each read below is a synchronous cross-process
    /// IPC round trip into the frontmost app, and an unresponsive app blocks the
    /// calling thread until the AX messaging timeout. On the main actor that froze
    /// the overlay and menu bar right at hotkey press; callers run this off-main
    /// (the AX *client* read APIs are thread-safe — see `systemFocusedElement`).
    nonisolated static func captureFieldContext() -> FocusedFieldContext {
      guard AXIsProcessTrusted(), let element = systemFocusedElement() else {
        return .unreachable
      }
      // Fetch all non-sensitive attributes on the focused element in one IPC
      // round trip rather than up to eight sequential ones. Fall back to
      // individual reads only if the target refuses the batched call outright.
      let batch = AXRead.multiple(element, fieldContextAttributes)
      let isSecure = isSecureElement(element, batch: batch)
      // All text reads are skipped for a secure field — the whole point of the guard
      // above — so the reads that feed them are skipped wholesale rather than each
      // being individually conditional.
      var prior: String?
      var following = InsertionSeparator.Following.unchanged
      var selected: String?
      if !isSecure {
        let selection =
          batch.succeeded
          ? batch[kAXSelectedTextRangeAttribute].flatMap(AXRead.asRange)
          : selectedTextRange(of: element)
        let characterCount = batch[kAXNumberOfCharactersAttribute] as? Int
        // `visibleTextOrNil` collapses an all-invisible read (e.g. Google Docs' lone
        // U+200B before the caret) to nil so it can't masquerade as real prior text.
        let edges = insertionEdges(
          of: element, selection: selection, characterCount: characterCount, maxChars: maxFieldChars
        )
        prior = visibleTextOrNil(edges.prior)
        following = edges.following
        // A bare caret (`length == 0`) has no selection; skip the extra
        // `kAXSelectedTextAttribute` IPC round trip on the 95% common case.
        if selection?.length != 0 {
          selected = selectedText(of: element, selection: selection, maxChars: maxFieldChars).trimmedNonEmpty()
        }
      }
      let window =
        batch.succeeded
        ? batch[kAXWindowAttribute].flatMap(AXRead.asElement)
        : AXRead.uncappedElement(element, kAXWindowAttribute)
      let title = window.flatMap { AXRead.string($0, kAXTitleAttribute) }
      var field = FocusedFieldContext(
        priorText: prior,
        selectedText: selected,
        windowTitle: clip(title, to: 120),
        fieldLabel: clip(fieldLabel(of: element, batch: batch), to: 80),
        security: isSecure ? .secure : .ordinary
      )
      field.following = following
      return field
    }

    /// Just the focused field's selected text, up to `maxChars` — the read the
    /// experimental read-aloud press makes (`SelectionSpeaker.focusedSelection`).
    /// A narrower traversal than `captureFieldContext` because it sits on the
    /// press path ahead of the dictate-or-speak decision, so every round trip it
    /// skips is latency a dictation press doesn't pay. Same secure-field guard,
    /// same off-main rule.
    nonisolated static func captureSelectedText(maxChars: Int) -> SelectionRead {
      guard AXIsProcessTrusted() else {
        return .noSelection
      }
      guard let focus = focusedElementForReading() else {
        return .unreadable
      }
      guard !focus.isSecure else {
        return .noSelection
      }
      let selection = selectedTextRange(of: focus.element)
      // A bare caret is the common case (every dictation press while read-aloud
      // is on), so skip `selectedText`'s `kAXSelectedText` fallback read for it.
      // That fallback is for elements that expose no range at all.
      if let selection, selection.length == 0 {
        return .noSelection
      }
      return selectionRead(
        rawSelectedText(of: focus.element, selection: selection, maxChars: maxChars),
        role: focus.role,
        maxChars: maxChars
      )
    }

    /// The focused element, its role, and whether its contents must stay unread,
    /// or nil when nothing is focused. Shared by both captures, so the
    /// password-field guard is spelled once. Each caller checks trust first,
    /// because they map an untrusted process differently.
    ///
    /// The whole decision, including the fail-closed arm, lives in
    /// `mustRedactContents`, where it is unit-tested. This needs a live AX element,
    /// so anything decided inline here would be covered by nothing. Reads through
    /// `AXRead`, the engine's one Accessibility read layer, as every read here does.
    nonisolated private static func focusedElementForReading() -> ReadableFocus? {
      guard let element = systemFocusedElement() else {
        return nil
      }
      let batch = AXRead.multiple(element, securityAttributes)
      let role =
        batch.succeeded
        ? (batch[kAXRoleAttribute] as? String)?.trimmedNonEmpty()
        : AXRead.string(element, kAXRoleAttribute)
      let isSecure = isSecureElement(element, batch: batch, role: role)
      return ReadableFocus(element: element, role: role, isSecure: isSecure)
    }

    nonisolated private static func isSecureElement(
      _ element: AXUIElement, batch: AXRead.Batch, role preloadedRole: String? = nil
    ) -> Bool {
      let role =
        preloadedRole
        ?? (batch.succeeded
          ? (batch[kAXRoleAttribute] as? String)?.trimmedNonEmpty()
          : AXRead.string(element, kAXRoleAttribute))
      let subrole =
        batch.succeeded
        ? (batch[kAXSubroleAttribute] as? String)?.trimmedNonEmpty()
        : AXRead.string(element, kAXSubroleAttribute)
      return mustRedactContents(role: role, subrole: subrole)
    }

    // Internal, not private: `hasEditableFocusedElement` in
    // FocusCapture+Editability.swift calls it from another file.
    /// The system-wide focused UI element, or `nil` when none is resolvable
    /// (process not trusted, or nothing focused). The Accessibility *client* read
    /// APIs are thread-safe, so this serves both the off-main context capture
    /// and the injector's off-main editability check.
    nonisolated static func systemFocusedElement() -> AXUIElement? {
      let system = AXUIElementCreateSystemWide()
      // Setting the timeout on the system-wide element applies it process-wide
      // (per AXUIElement.h), bounding this focused-element lookup AND every later
      // read — including ones on *other* element refs a per-element timeout would
      // miss (the window element behind `windowTitle`, the editability probes).
      AXUIElementSetMessagingTimeout(system, axMessagingTimeoutSeconds)
      return AXRead.uncappedElement(system, kAXFocusedUIElementAttribute)
    }

    /// The element's selected text range — a zero-length range when there's just a
    /// caret — or `nil` when it exposes no readable selection. Its `location` is the
    /// insertion point.
    nonisolated static func selectedTextRange(of element: AXUIElement) -> CFRange? {
      AXRead.value(element, kAXSelectedTextRangeAttribute).flatMap(AXRead.asRange)
    }

    /// The element's text for `range` via the parameterized "string for range"
    /// attribute, so only the slice asked for crosses Accessibility IPC rather than
    /// the whole field value. Shared by the prior-text and selected-text reads,
    /// which differ only in the range they request and how they post-process it.
    nonisolated private static func string(of element: AXUIElement, in range: CFRange) -> String? {
      var range = range
      guard let axRange = unsafe AXValueCreate(.cfRange, &range) else {
        return nil
      }
      var sliceRef: CFTypeRef?
      guard
        unsafe AXUIElementCopyParameterizedAttributeValue(
          element, kAXStringForRangeParameterizedAttribute as CFString, axRange, &sliceRef
        )
          == .success,
        let slice = sliceRef as? String
      else {
        return nil
      }
      return slice
    }

    /// The two sides of a paste flank the selection, even when it is empty.
    nonisolated private static func insertionEdges(
      of element: AXUIElement, selection: CFRange?, characterCount: Int?, maxChars: Int
    ) -> (prior: String?, following: InsertionSeparator.Following) {
      // Insertion point = the location of the (possibly empty) selected range.
      let caret = selection?.location ?? -1
      let end = selection.flatMap { selectionEnd(location: $0.location, length: $0.length) }
      let availableAfter =
        if let end, let characterCount {
          max(0, characterCount - end)
        } else {
          Int?.none
        }

      // When the caret is at position 0 and the field's length is known, nothing
      // precedes the cursor — avoid reading the full `kAXValueAttribute` over IPC.
      if caret == 0, let characterCount {
        guard characterCount > 0, let end else {
          return (nil, .unchanged)
        }
        let following = followingBoundary(available: availableAfter) { length in
          string(of: element, in: CFRange(location: end, length: length))
        }
        return (nil, following)
      }

      // Prefer the parameterized "string for range" so we read only the slice we
      // need (cheap even in huge documents) rather than the whole field value.
      if caret > 0 {
        let start = max(0, caret - maxChars)
        if let slice = string(of: element, in: CFRange(location: start, length: caret - start)),
          !slice.isEmpty
        {
          guard let end else {
            return (slice, .unchanged)
          }
          let following = followingBoundary(available: availableAfter) { length in
            string(of: element, in: CFRange(location: end, length: length))
          }
          return (slice, following)
        }
      }

      // Fallback: read the full value and clip to the caret (or the tail). Read it
      // RAW — `caret` is a UTF-16 offset into the untrimmed value, so a trimmed
      // string would be indexed with offsets that no longer refer to it.
      let full = AXRead.rawString(element, kAXValueAttribute) ?? ""
      return (priorSlice(full: full, caret: caret, maxChars: maxChars), followingBoundary(full: full, end: end))
    }

    /// Up to `maxChars` of selected text, or `nil` when the element exposes no
    /// readable selection. Slices `selection` through the parameterized
    /// string-for-range attribute first so a huge highlight does not copy the full
    /// selection across Accessibility IPC before being clipped locally; falls back
    /// to `kAXSelectedText` for elements that expose no string-for-range.
    nonisolated private static func selectedText(
      of element: AXUIElement, selection: CFRange?, maxChars: Int
    ) -> String? {
      selectionText(rawSelectedText(of: element, selection: selection, maxChars: maxChars), maxChars: maxChars)
    }

    /// The selection exactly as the element answered it — the selected range's
    /// slice, else `kAXSelectedText` — or nil when the element answered neither.
    /// Unfiltered, so `captureSelectedText` can tell an element that holds no
    /// visible selection from one that won't say (`selectionRead`).
    nonisolated private static func rawSelectedText(
      of element: AXUIElement, selection: CFRange?, maxChars: Int
    ) -> String? {
      if var selectedRange = selection, selectedRange.length > 0 {
        selectedRange.length = min(selectedRange.length, maxChars)
        if let slice = string(of: element, in: selectedRange) {
          return slice
        }
      }
      return AXRead.rawString(element, kAXSelectedTextAttribute)
    }

    /// A short, human-meaningful label for the field, chosen by priority from the
    /// attributes the focused element exposes.
    nonisolated private static func fieldLabel(of element: AXUIElement, batch: AXRead.Batch) -> String? {
      if batch.succeeded {
        return selectLabel(
          placeholder: (batch[kAXPlaceholderValueAttribute] as? String)?.trimmedNonEmpty(),
          description: (batch[kAXDescriptionAttribute] as? String)?.trimmedNonEmpty(),
          title: (batch[kAXTitleAttribute] as? String)?.trimmedNonEmpty(),
          roleDescription: (batch[kAXRoleDescriptionAttribute] as? String)?.trimmedNonEmpty()
        )
      }
      return selectLabel(
        placeholder: AXRead.string(element, kAXPlaceholderValueAttribute),
        description: AXRead.string(element, kAXDescriptionAttribute),
        title: AXRead.string(element, kAXTitleAttribute),
        roleDescription: AXRead.string(element, kAXRoleDescriptionAttribute)
      )
    }
  }
#endif
