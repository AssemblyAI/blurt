// mutate-not-target: SwiftUI layout and accessibility modifiers need a rendered view to verify.
import SwiftUI

struct ExternalLink: View {
  let title: LocalizedStringKey
  let destination: URL

  var body: some View {
    Link(destination: destination) {
      HStack {
        Text(title)
        Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).accessibilityHidden(true)
      }
      .fixedSize(horizontal: false, vertical: true)
    }
  }
}
