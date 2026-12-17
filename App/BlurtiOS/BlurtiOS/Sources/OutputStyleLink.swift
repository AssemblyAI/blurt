import BlurtDesign
import BlurtEngine
import SwiftUI

/// Show the current selection before opening the list of styles.
struct OutputStyleLink: View {
  @AppStorage(StyleProfileStore.defaultsKey)
  private var profilesRaw = ""
  @AppStorage(StyleProfileStore.activeDefaultsKey)
  private var activeRaw = ""
  private let styles = StyleProfileStore()

  private var profiles: [StyleProfile] { styles.profiles(decoding: profilesRaw) }
  private var activeStyle: StyleProfile? { StyleProfileStore.active(in: profiles, id: activeRaw) }

  var body: some View {
    NavigationLink {
      StylesView()
    } label: {
      LabeledContent {
        Text(activeStyle?.name ?? StyleProfileStore.defaultStyleName).foregroundStyle(BlurtBrand.muted)
      } label: {
        Label("Writing Style", systemImage: "textformat").foregroundStyle(Color.primary)
      }
    }
  }
}
