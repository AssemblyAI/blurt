import BlurtDesign
import BlurtEngine
import SwiftUI

/// Show the current selection before opening the list of styles.
struct OutputStyleLink: View {
  var styles: ObservedStyles

  var body: some View {
    NavigationLink {
      StylesView(styles: styles)
    } label: {
      LabeledContent {
        Text(styles.selection.active?.name ?? StyleProfileStore.defaultStyleName).foregroundStyle(BlurtBrand.muted)
      } label: {
        Text("Writing Style").foregroundStyle(Color.primary)
      }
    }
  }
}
