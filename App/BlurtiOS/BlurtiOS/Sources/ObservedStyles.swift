import BlurtEngine
import SwiftUI

/// Read both slots together so the list and its Settings link follow a
/// keyboard selection or an edit to the selected profile's name.
struct ObservedStyles: DynamicProperty {
  @AppStorage(StyleProfileStore.defaultsKey)
  private var profilesRaw = ""
  @AppStorage(StyleProfileStore.activeDefaultsKey)
  private var activeRaw = ""

  var selection: (profiles: [StyleProfile], active: StyleProfile?) {
    let profiles = StyleProfileStore().profiles(decoding: profilesRaw)
    return (profiles, StyleProfileStore.active(in: profiles, id: activeRaw))
  }
}
