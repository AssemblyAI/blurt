import AssemblyAI
import BlurtEngine
import Foundation
import UIKit

// MARK: - The keys that are Blurt's: the term field's, and the undo

extension KeyboardModel {
  // MARK: Quick-add key term

  /// The most characters a highlighted word may have and still be offered as
  /// a key term: a name or a phrase, not a sentence.
  package static let termLengthCap = 48

  /// How long the + (or the chip) shows its check after a term was saved.
  package static let termNoticeDwell: TimeInterval = 1.2
  /// How long "Key terms full" holds the status line: a sentence to read,
  /// not a check to glance at.
  package static let termsFullDwell: TimeInterval = 2.5

  package var canSaveTerm: Bool {
    termDraft.trimmedNonEmpty() != nil && termWarning == nil
  }

  /// An existing term can still replace a different highlighted spelling.
  package var termWarning: String? {
    guard let draft = termDraft.trimmedNonEmpty() else {
      return nil
    }
    guard Self.termCandidate(from: draft) != nil else {
      return draft.count > Self.termLengthCap ? "Too long" : "Invalid term"
    }
    if termListIsFull(adding: draft) {
      return "List full"
    }
    if let original = termDraftFromSelection, original != draft {
      return nil
    }
    return KeyTermList.contains(draft, in: store.keyTerms) ? "Already added" : nil
  }

  /// A selection as a key term: trimmed, on one line, short enough to be a
  /// name or a phrase. Nil when it is none of those, or nothing is selected.
  /// Never one with a comma: the list is stored comma-separated
  /// (`store.keyTerms`), so "Acme, Inc" would come back as two terms —
  /// the chip's one tap would add "Acme" and "Inc", call the phrase known,
  /// and offer it again as new the next time it was highlighted.
  package static func termCandidate(from selected: String?) -> String? {
    guard let trimmed = selected.trimmedNonEmpty(), trimmed.count <= termLengthCap,
      !trimmed.contains(where: \.isNewline), !trimmed.contains(",")
    else {
      return nil
    }
    return trimmed
  }

  /// Whether `term` would be a new key term with the list already holding
  /// `KeyTerms.termCap`: a request sends only the first that many, the user's
  /// own first, so one added past them would show its check and never be sent.
  /// A list already over the cap (an import may take it there) is left as it
  /// is; only adding to it is refused.
  package func termListIsFull(adding term: String) -> Bool {
    let terms = store.keyTerms
    return terms.count >= KeyTerms.termCap && !KeyTermList.contains(term, in: terms)
  }

  /// A character typed while the term field is open goes into the term, not
  /// the host. (The host's typing is KeyboardKit's.) Never a comma, for
  /// `termCandidate`'s reason: "Acme, Inc" would be saved as two terms, and
  /// past `termListIsFull`'s one-term check, so a list at 99 grew to 101.
  package func termType(_ text: String) {
    guard termDraft != nil else {
      return
    }
    termDraft?.append(contentsOf: text.filter { $0 != "," })
  }

  /// A space in the term: one between words, never a run and never first.
  package func termSpace() {
    guard let draft = termDraft, !draft.isEmpty, !draft.hasSuffix(" ") else {
      return
    }
    termDraft?.append(" ")
  }

  package func termDelete() {
    guard termDraft != nil else {
      return
    }
    _ = termDraft?.popLast()
  }

  /// Return saves the term.
  package func termReturn() {
    guard termDraft != nil else {
      return
    }
    saveTerm()
  }

  /// The keyboard's own edit to the host's text replaces whatever was
  /// highlighted: the chip follows at once, not on the host's next
  /// notification.
  package func hostEdited() {
    readSelection()
    guard termDraft == nil, let proxy else {
      suggestions.reset()
      return
    }
    suggestions.typed(in: proxy, terms: hasFullAccess ? store.keyTerms : [])
  }

  /// What is highlighted in the host's text, as a key-term candidate, and
  /// whether Blurt has it already. The list lives in the App Group, so only
  /// with Full Access — without it there is nothing the chip could do. A word
  /// the chip is done with (`dismissedSelection`) shows no chip while the
  /// same highlight stands.
  package func readSelection() {
    guard hasFullAccess, let term = Self.termCandidate(from: proxy?.selectedText) else {
      selectedTerm = nil
      selectedTermIsKnown = false
      dismissedSelection = nil
      return
    }
    if let dismissed = dismissedSelection {
      guard dismissed.caseInsensitiveCompare(term) != .orderedSame else {
        selectedTerm = nil
        selectedTermIsKnown = false
        return
      }
      dismissedSelection = nil
    }
    selectedTerm = term
    selectedTermIsKnown = KeyTermList.contains(term, in: store.keyTerms)
  }

  /// The chip: the highlighted word goes into Blurt's key terms as it stands
  /// — one tap, no typing, the text untouched. The chip shows its check for
  /// the notice's moment and then gives way to the + (`dismissSelection`),
  /// highlight or not: the host may keep the word highlighted for as long as
  /// the user leaves it, and a chip that stayed with it read as stuck. A tap
  /// on a chip for a word Blurt already has puts the + back at once.
  package func addSelectedTerm() {
    guard let term = selectedTerm else {
      return
    }
    guard !selectedTermIsKnown else {
      dismissSelection()
      return
    }
    guard !termListIsFull(adding: term) else {
      noteTermListFull()
      return
    }
    store.addKeyTerm(term)
    selectedTermIsKnown = true
    noteTermSaved(thenDismissChip: true)
  }

  /// The chip is done with the highlighted word: the + comes back and stays
  /// back while that highlight stands (`KeyboardModel.dismissedSelection`).
  package func dismissSelection() {
    dismissedSelection = selectedTerm
    selectedTerm = nil
    selectedTermIsKnown = false
  }

  /// The voice bar becomes a field and the keys type into it. If the user
  /// had selected a word — the one Blurt got wrong — it is the starting
  /// point, and saving also replaces it in the text with what they typed.
  /// Close a dictation in flight before editing a term (`endDictation`). From
  /// the plain + a recording is released and the words still land; from a
  /// highlighted word it is cancelled: the words would land *over* the word
  /// being fixed (a result replaces the selection), and the user's intent is
  /// the word. Words already being transcribed follow the same rule: from
  /// the plain + they still land (the mic is off; there is nothing to stop),
  /// from a highlighted word they are cancelled. The gate stays the
  /// handshake's: it comes up when the stop is answered, not here.
  package func beginAddingTerm() {
    suggestions.reset()
    let seed = Self.termCandidate(from: proxy?.selectedText) ?? ""
    stylePickerOpen = false
    endDictation(keepWords: seed.isEmpty)
    termDraftFromSelection = seed.isEmpty ? nil : seed
    termHostBaseline = proxy?.documentContextBeforeInput ?? ""
    termHostBaselineAfter = proxy?.documentContextAfterInput ?? ""
    termDraft = seed
  }

  /// Closes the term field: the draft and the baselines it was typed against
  /// only mean something together, so they are cleared together.
  package func endTermField() {
    termDraft = nil
    termDraftFromSelection = nil
    termHostBaseline = nil
    termHostBaselineAfter = nil
  }

  package func cancelAddingTerm() {
    endTermField()
    // The highlight may still stand: the chip comes back as it is now.
    readSelection()
  }

  /// Saves the term to Blurt's key terms — read on the very next dictation —
  /// and, when it began as a selection, puts it into the text in place of the
  /// misheard word.
  package func saveTerm() {
    guard let draft = termDraft.trimmedNonEmpty() else {
      cancelAddingTerm()
      return
    }
    // The field stays open with what was typed: the user can cancel, or make
    // room in Blurt and come back to it.
    guard !termListIsFull(adding: draft) else {
      noteTermListFull()
      return
    }
    guard canSaveTerm else {
      return
    }
    store.addKeyTerm(draft)
    // Out of the mode before touching the text, so the field's own change
    // notification can't read the replacement as typing to claim.
    let original = termDraftFromSelection
    let baseline = termHostBaseline
    endTermField()
    // Only while the highlight the field opened over still stands where it
    // was: the host may report a selection a moment after the user moved on,
    // and inserting then would put the word in twice.
    if let original, original != draft, let selected = proxy?.selectedText,
      selected.trimmedNonEmpty() == original,
      (proxy?.documentContextBeforeInput ?? "") == (baseline ?? "")
    {
      // The selection may have carried the spaces around the word; keep them.
      let lead = selected.prefix(while: \.isWhitespace)
      let trail = selected.reversed().prefix(while: \.isWhitespace).reversed()
      proxy?.insertText(String(lead) + draft + String(trail))
    }
    // The word is saved; whatever is still highlighted, the + is back with
    // its check, not a chip for the word just dealt with.
    readSelection()
    dismissSelection()
    noteTermSaved(thenDismissChip: false)
  }

  /// A success haptic, and the + (or the chip) shows a check for a moment;
  /// after it, the chip gives way to the + when asked — only if it is still
  /// the chip for the word that was saved: a word highlighted meanwhile
  /// keeps its own chip.
  private func noteTermSaved(thenDismissChip: Bool) {
    if hasFullAccess { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    termSavedAt = Date()
    termListFullAt = nil
    termNotice?.cancel()
    let saved = selectedTerm
    let clock = clock
    termNotice = Task { [weak self] in
      try? await clock.sleep(for: .seconds(Self.termNoticeDwell))
      guard !Task.isCancelled, let self else {
        return
      }
      termSavedAt = nil
      if thenDismissChip, let saved, let current = selectedTerm,
        current.caseInsensitiveCompare(saved) == .orderedSame
      {
        dismissSelection()
      }
    }
  }

  /// An error haptic, and the status line says the list is full for a moment
  /// (`statusLine`). Nothing is saved and the chip stays, still a +.
  private func noteTermListFull() {
    if hasFullAccess { UINotificationFeedbackGenerator().notificationOccurred(.error) }
    termSavedAt = nil
    termListFullAt = Date()
    termNotice?.cancel()
    let clock = clock
    termNotice = Task { [weak self] in
      try? await clock.sleep(for: .seconds(Self.termsFullDwell))
      guard !Task.isCancelled, let self else {
        return
      }
      termListFullAt = nil
    }
  }

  #if DEBUG
    /// Brings the app forward for setup or when a standalone keyboard
    /// recording is unavailable, at the URL the
    /// handshake chose (`BlurtShared.startURL`, `setupURL`). iOS gives
    /// extensions no `UIApplication.shared`, so this walks the responder chain
    /// to the application object and asks it, the way every keyboard that
    /// opens its app does. With `open(_:options:)`: since iOS 18 the old
    /// `openURL:` only logs "BUG IN CLIENT OF UIKIT" and opens nothing. The
    /// log says whether an application was there to ask: nothing here can
    /// tell whether it then opened (a later iOS may refuse an extension
    /// without Full Access), so the setup line stays up until the app answers.
    package func openApp(url: URL) {
      guard let controller else {
        KeyboardLog.hop(url, asked: false)
        return
      }
      var responder: UIResponder? = controller
      while let current = responder {
        if let application = current as? UIApplication {
          KeyboardLog.hop(url, asked: true)
          urlOpener(application, url)
          return
        }
        responder = current.next
      }
      KeyboardLog.hop(url, asked: false)
    }
  #endif
}
