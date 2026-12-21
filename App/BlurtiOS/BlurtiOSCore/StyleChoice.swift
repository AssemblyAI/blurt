/// A style the keyboard picked (`StyleMenu.Item.id`), waiting in the App
/// Group for the app to make it the active one (`StyleSync.applyChoice`).
/// The app applies the choice on the signal or at launch, then clears it.
package nonisolated struct StyleChoice: Codable, Equatable, Sendable {
  package let id: String

  package init(id: String) {
    self.id = id
  }
}
