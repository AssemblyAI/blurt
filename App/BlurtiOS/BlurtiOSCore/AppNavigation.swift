package import Foundation
import Observation

/// Only modal editors lose their draft when a keyboard link changes sheets.
/// A voice note stays on the Library stack across both destinations.
@MainActor
@Observable
package final class AppNavigation {
  package enum Tab { case dictate, library, words }
  package enum Link { case words, settings }

  package var tab: Tab
  package var showsSettings = false
  package var hasUnsavedSheet = false
  package var pending: Link?

  package init(tab: Tab = .dictate) {
    self.tab = tab
  }

  /// Matches `blurt://settings` and `blurt://words` case-insensitively on scheme and host.
  package static func link(for url: URL) -> Link? {
    guard url.scheme?.caseInsensitiveCompare(BlurtShared.urlScheme) == .orderedSame,
      let host = url.host?.lowercased()
    else {
      return nil
    }
    switch host {
    case "settings":
      return .settings

    case "words":
      return .words

    default:
      return nil
    }
  }

  package func request(_ link: Link) {
    if hasUnsavedSheet, showsSettings != (link == .settings) {
      pending = link
      return
    }
    open(link)
  }

  package func open(_ link: Link) {
    pending = nil
    showsSettings = link == .settings
    if link == .words { tab = .words }
  }
}
