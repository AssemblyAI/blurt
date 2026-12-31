import BlurtEngine
import UIKit

/// Keep the actual insertion, including any spaces Blurt supplied, in this keyboard only.
/// A host can truncate the text it shares. Never delete past the text we can verify.
struct DictationEdit {
  let document: UUID
  let insertion: String
  let replaced: String?
  let before: String
  let after: String

  @MainActor
  func matches(_ proxy: (any UITextDocumentProxy)?) -> Bool {
    guard let proxy, !proxy.isPasswordField, proxy.selectedText?.isEmpty != false,
      let current = proxy.documentContextBeforeInput, current.hasSuffix(insertion),
      proxy.safeDocumentIdentifier == document
    else {
      return false
    }
    return current.dropLast(insertion.count) == before && (proxy.documentContextAfterInput ?? "") == after
  }
}

extension KeyboardModel {
  package var canUndoDictation: Bool { lastDictation != nil && isSettled }

  /// Insert at the live cursor, after validating the recipient.
  func insertDictation(_ text: String, into proxy: any UITextDocumentProxy) {
    resetEditing()
    let secure = proxy.isPasswordField
    let before = secure ? nil : proxy.documentContextBeforeInput
    let after = secure ? nil : proxy.documentContextAfterInput
    let selected = secure ? nil : proxy.selectedText
    let insertion = InsertionSeparator.forInsertion(text, after: before, before: after, replacing: selected)
    guard !insertion.isEmpty else {
      return
    }
    let edit =
      secure
      ? nil
      : proxy.safeDocumentIdentifier.map { document in
        DictationEdit(
          document: document,
          insertion: insertion,
          replaced: selected,
          before: before ?? "",
          after: after ?? ""
        )
      }
    proxy.insertText(insertion)
    refreshReturnKey(in: proxy)
    if let edit, edit.matches(proxy) { lastDictation = edit }
  }

  package func undoDictation() {
    let edit = lastDictation
    lastDictation = nil
    guard isOnScreen, isSettled, let edit, let proxy, edit.matches(proxy) else {
      return
    }
    for _ in edit.insertion { proxy.deleteBackward() }
    if let replaced = edit.replaced, !replaced.isEmpty { proxy.insertText(replaced) }
    refreshReturnKey(in: proxy)
  }

  package func hostEdited() {
    lastDictation = nil
    store.remove(forKey: PausedDictation.key)
    guard let proxy else {
      suggestions.reset()
      return
    }
    refreshReturnKey(in: proxy)
    suggestions.typed(in: proxy, terms: suggestions.savedTerms(in: hasFullAccess ? store : nil), background: true)
  }
}
