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
      proxy.documentIdentifier == document
    else {
      return false
    }
    return current.dropLast(insertion.count) == before && (proxy.documentContextAfterInput ?? "") == after
  }
}

extension KeyboardModel {
  package var canUndoDictation: Bool { lastDictation != nil && isSettled }

  /// Both recording paths insert at the live cursor, after validating the recipient.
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
      : DictationEdit(
        document: proxy.documentIdentifier,
        insertion: insertion,
        replaced: selected,
        before: before ?? "",
        after: after ?? ""
      )
    proxy.insertText(insertion)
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
  }

  package func hostEdited() {
    lastDictation = nil
    guard let proxy else {
      suggestions.reset()
      return
    }
    suggestions.typed(in: proxy, terms: suggestions.savedTerms(in: hasFullAccess ? store : nil))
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
