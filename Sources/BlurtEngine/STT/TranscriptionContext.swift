/// Everything captured at dictation start about where the user is typing:
/// the frontmost app, the focused window and field, the text around the cursor,
/// the user's recent dictations, and the user's key terms.
///
/// **Most of it never leaves the machine.** Only `recentTranscripts` and
/// `priorText` go on the wire, as the request's `stt_prompt` string
/// (`STTPrompt.text`); `keyTerms` and `styleInstructions` ride separate request
/// fields.
/// The rest is collected for local work — paste spacing, the injector's window
/// identity, the developer-mode log — and each field below says which it is. A
/// field's presence here is not permission to send it; widening what is sent is
/// a deliberate decision, not a wiring detail.
///
/// Every field is optional or empty-able: whichever is available is used, and an
/// entirely empty context sends no context at all (the model then works from the
/// audio alone).
public struct TranscriptionContext: Sendable, Equatable {
  /// The frontmost application's display name (e.g. "Slack", "Xcode").
  /// **Local only, not sent**: it identifies the paste target and labels the
  /// developer-mode log entry.
  public let appName: String?

  /// The focused window's title (e.g. "Re: Q3 pricing — Gmail", a document
  /// name, a Slack channel). **Local only, not sent** — it is the most
  /// revealing signal captured. `KeyInjector` uses it to recognize the captured
  /// window (a browser hosts many unrelated tabs under one PID), and the
  /// developer-mode log records it.
  public let windowTitle: String?

  /// A short label for the focused field (placeholder/title/role, e.g. "To",
  /// "Subject", "Search", "Message"). **Local only, not sent**; it appears in
  /// the developer-mode log.
  public let fieldLabel: String?

  /// Text immediately preceding the insertion point in the focused field.
  /// **Sent**, as the *last* line of `stt_prompt`, so the transcript
  /// continues naturally from what is already there — the one focus signal that
  /// goes on the wire. Last because it is the turn the utterance most immediately
  /// follows. Also drives the paste's leading separator. Raw as captured: the
  /// text shortcut expansions it may hold are scrubbed on the way out, in
  /// `STTPrompt` (see `textShortcuts`).
  public let priorText: String?

  /// The text currently selected in the focused field, when any. Dictating with
  /// a selection replaces it (the paste overwrites the highlighted range).
  /// **Local only, not sent**; it appears in the developer-mode log.
  public let selectedText: String?

  /// The user's own recent dictations, **oldest first** — what they said into
  /// Blurt before this press, from `RecentDictations`. Like `keyTerms` this isn't
  /// per-utterance focus state; it's session history, carried on the same
  /// snapshot so the request has one source. **Sent**, as the leading
  /// `stt_prompt` lines ahead of `priorText`, so a run of dictations
  /// reads to the model as one continuing dialogue rather than N unrelated clips.
  public let recentTranscripts: [String]

  /// Whether the focused field is a password input, as the capture read it
  /// (`FocusedFieldContext.security`). **Local only, not sent.** A three-way
  /// verdict:
  ///
  /// - `.secure`: the capture **refused** to read the field — a password input,
  ///   or an element with an unreadable role (`FocusCapture.mustRedactContents`
  ///   fails closed). It exists to stop the *outgoing* half of the same leak the
  ///   read guard covers: a transcript dictated *into* a secure field is the
  ///   secret, so `DictationSession` declines to remember it as history rather
  ///   than replaying it as an `stt_prompt` line in every later dictation. Nil
  ///   focus signals mean "we read nothing"; this means "we refused".
  /// - `.unknown`: the capture could not reach a focused element at all, so it
  ///   cannot say whether the target is a password field. The dictation is still
  ///   remembered for the Recent list, but marked never to be replayed in
  ///   `stt_prompt` (`RecentDictations.Entry.replayable`).
  /// - `.ordinary`: neither.
  public let targetSecurity: TargetSecurity

  /// User-configured domain vocabulary (names, jargon, product names), sourced
  /// from `KeyTermsStore`. Like `recentTranscripts` this isn't per-utterance
  /// focus state — it's the same list every time. **Sent**, but not as context:
  /// it goes as the request's own keyterms field, `keyterms_prompt` (see
  /// `KeyTerms`).
  public let keyTerms: [String]

  /// The user's text shortcuts, from `TextShortcutStore`. **Not sent**: `STTPrompt`
  /// uses them to put any pasted expansion in `priorText` back to its trigger
  /// (`TextShortcutExpander.redactingExpansions`), so a saved replacement never
  /// rides `stt_prompt`. Empty when there is no `priorText` to scrub.
  public let textShortcuts: [TextShortcut]

  /// The style this press resolved (`PressStyle`) — the trigger key's, else the
  /// main window's selection. Like `keyTerms` it isn't focus state, and it is
  /// **sent**, but not as context: it is appended to the request's cleanup
  /// instruction, `llm_instruction` (`CleanupInstruction.sendable(appending:)`).
  /// Nil under base styling.
  public let styleInstructions: String?

  /// The script the press asked the rewrite to write in (`PressStyle.script`).
  /// Sent the way `styleInstructions` is, as part of the cleanup instruction —
  /// the API has no field for it. `.native`, the default, adds nothing.
  public let outputScript: OutputScript

  /// True when no focus field carries usable (non-whitespace) content, there is no
  /// history, no key terms, no style, the native script, and the target wasn't secure. Covers every signal,
  /// including the ones that stay local, so it answers "is this snapshot worth
  /// carrying at all" — not "will this send context", which only
  /// `recentTranscripts` and `priorText` decide.
  ///
  /// So a non-nil context does **not** mean the Accessibility read found
  /// anything: key terms, history or a style alone keep it, because the session
  /// collapses an empty snapshot to `nil` and these would be dropped from the
  /// request with it. Readers that care about the focused field read its fields
  /// (`priorText`, `windowTitle`, …), never the context's presence.
  ///
  /// A `targetSecurity` other than `.ordinary` counts, even though it is a verdict
  /// rather than content: the session collapses an empty snapshot to `nil`, and a
  /// secure target reduced to `nil` would be indistinguishable from an ordinary
  /// one — so the transcript would be remembered as history after all, which is
  /// the one thing the verdict exists to prevent. `.unknown` counts for the same
  /// reason.
  public var isEmpty: Bool {
    targetSecurity == .ordinary && outputScript == .native && keyTerms.isEmpty && recentTranscripts.isEmpty
      && [appName, windowTitle, fieldLabel, priorText, selectedText, styleInstructions].allSatisfy { field in
        field.trimmedNonEmpty() == nil
      }
  }

  public init(
    appName: String?,
    priorText: String?,
    windowTitle: String? = nil,
    fieldLabel: String? = nil,
    selectedText: String? = nil,
    recentTranscripts: [String] = [],
    keyTerms: [String] = [],
    textShortcuts: [TextShortcut] = [],
    styleInstructions: String? = nil,
    outputScript: OutputScript = .native,
    targetSecurity: TargetSecurity = .ordinary
  ) {
    self.appName = appName
    self.windowTitle = windowTitle
    self.fieldLabel = fieldLabel
    self.priorText = priorText
    self.selectedText = selectedText
    self.recentTranscripts = recentTranscripts
    self.keyTerms = keyTerms
    self.textShortcuts = textShortcuts
    self.styleInstructions = styleInstructions
    self.outputScript = outputScript
    self.targetSecurity = targetSecurity
  }
}
