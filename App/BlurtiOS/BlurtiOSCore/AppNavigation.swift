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
