import Foundation

/// A style the keyboard picked (`StyleMenu.Item.id`), waiting in the App
/// Group for the app to make it the active one (`StyleSync.applyChoice`).
/// The app applies it on the keyboard's signal, at launch, and as the next
/// press arrives, then removes it — so it never lingers to undo a pick made
/// later on the home screen.
package nonisolated struct StyleChoice: Codable, Equatable, Sendable {
  package let id: String

  package init(id: String) {
    self.id = id
  }
}
