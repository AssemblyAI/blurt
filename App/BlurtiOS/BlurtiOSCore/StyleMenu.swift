import BlurtEngine
import Foundation

/// The styles as the keyboard lists them: **Default** first, then each of the
/// app's profiles by name, and which one is active. The app keeps its styles
/// in its own defaults, where the engine reads them at every press
/// (`PressStyle`), and the keyboard can't reach those — so the app mirrors
/// this much into the App Group (`StyleSync.publish`). Names only. Standalone
/// dictation reads instructions separately from `KeyboardPreferences`.
package nonisolated struct StyleMenu: Codable, Equatable, Sendable {
  /// One style the keyboard can pick: its id as the active-style slot spells
  /// it (`StyleProfileStore.defaultStyleID` for Default, a profile's
  /// `uuidString` otherwise) and the name on its chip.
  package nonisolated struct Item: Codable, Equatable, Identifiable, Sendable {
    package let id: String
    package let name: String

    package init(id: String, name: String) {
      self.id = id
      self.name = name
    }
  }

  /// Default's item: base styling, no profile's instructions appended.
  package static var defaultItem: Item {
    Item(id: StyleProfileStore.defaultStyleID, name: StyleProfileStore.defaultStyleName)
  }

  /// Default, then the profiles in the user's own order.
  package let items: [Item]
  /// The active item's id: what the next dictation is styled with.
  package let activeID: String

  /// The active item, or Default if the id names nothing listed.
  package var active: Item {
    items.first { $0.id == activeID } ?? Self.defaultItem
  }

  /// Whether there is anything to pick between: Default alone is no choice,
  /// and the keyboard shows no chip for it.
  package var hasChoices: Bool { items.count > 1 }

  package init(items: [Item], activeID: String) {
    self.items = items
    self.activeID = activeID
  }

  /// The menu for `profiles` with the active-style slot holding `activeRaw`,
  /// resolved the way a press resolves it (`StyleProfileStore.active`), so the
  /// chip names the style the next dictation really uses.
  package init(profiles: [StyleProfile], activeRaw: String) {
    let resolved = StyleProfileStore.active(in: profiles, id: activeRaw)
    self.init(
      items: [Self.defaultItem] + profiles.map { Item(id: $0.id.uuidString, name: $0.name) },
      activeID: resolved?.id.uuidString ?? StyleProfileStore.defaultStyleID
    )
  }

  /// This menu with `id` active, as the keyboard shows it while its pick is
  /// on its way to the app. Unchanged if `id` names nothing listed.
  package func choosing(_ id: String) -> Self {
    guard items.contains(where: { $0.id == id }) else {
      return self
    }
    return Self(items: items, activeID: id)
  }
}
