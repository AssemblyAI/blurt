import UIKit

extension KeyboardModel {
  package func hostEdited() {
    guard let proxy else {
      suggestions.reset()
      return
    }
    suggestions.typed(in: proxy, terms: hasFullAccess ? store.keyTerms : [])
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
