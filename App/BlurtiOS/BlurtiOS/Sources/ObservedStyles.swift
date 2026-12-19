import BlurtEngine
import SwiftUI

/// Read both slots together so the list and its Settings link follow a
/// keyboard selection or an edit to the selected profile's name.
struct ObservedStyles: DynamicProperty {
  let store: StyleProfileStore
  @AppStorage private var profilesRaw: String
  @AppStorage private var activeRaw: String

  var selection: (profiles: [StyleProfile], active: StyleProfile?) {
    let profiles = store.profiles(decoding: profilesRaw)
    return (profiles, StyleProfileStore.active(in: profiles, id: activeRaw))
  }

  init(defaults: UserDefaults) {
    store = StyleProfileStore(defaults: defaults)
    _profilesRaw = AppStorage(wrappedValue: "", StyleProfileStore.defaultsKey, store: defaults)
    _activeRaw = AppStorage(wrappedValue: "", StyleProfileStore.activeDefaultsKey, store: defaults)
  }
}
