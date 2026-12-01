import BlurtEngine
import Foundation

/// The app's half of the keyboard's style picker. The app's styles live in
/// its own defaults — the engine reads them there at every press
/// (`PressStyle`) — which the keyboard can't reach. So the app publishes
/// their names to the App Group (`StyleMenu`), and applies the keyboard's
/// pick (`StyleChoice`) back into its own defaults, where the very next
/// press reads it. A pick is sticky, exactly as a tap on the app's own
/// style chips is (`StyleProfileStore.activate`).
package enum StyleSync {
  /// Writes the menu for the styles in `defaults` to `store`, and signals the
  /// keyboard, when it differs from what is there. Answers whether it wrote.
  @discardableResult
  package static func publish(from defaults: UserDefaults, to store: SharedStore) -> Bool {
    let styles = StyleProfileStore(defaults: defaults)
    let menu = StyleMenu(
      profiles: styles.profiles,
      activeRaw: defaults.string(forKey: StyleProfileStore.activeDefaultsKey) ?? ""
    )
    guard store.styleMenu != menu else {
      return false
    }
    store.styleMenu = menu
    store.post(BlurtShared.Signal.styles)
    return true
  }

  /// Makes the keyboard's pending pick the active style in `defaults`, clears
  /// it, and republishes — signalling even when nothing changed, so the
  /// keyboard drops the pick it was showing for the menu the app confirms. A
  /// pick naming a style deleted since is dropped, and the active one stays.
  /// Answers whether there was a pick.
  @discardableResult
  package static func applyChoice(from store: SharedStore, to defaults: UserDefaults) -> Bool {
    guard let choice = store.styleChoice else {
      return false
    }
    // Only this pick is cleared: one the keyboard wrote since stays for its
    // own signal, rather than being lost between the read and the clear.
    if store.styleChoice == choice { store.styleChoice = nil }
    let styles = StyleProfileStore(defaults: defaults)
    if choice.id == StyleProfileStore.defaultStyleID {
      styles.activateDefault()
    } else if let profile = styles.profiles.first(where: { $0.id.uuidString == choice.id }) {
      styles.activate(profile)
    }
    if !publish(from: defaults, to: store) {
      store.post(BlurtShared.Signal.styles)
    }
    return true
  }
}
