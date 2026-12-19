import SwiftUI

/// Short panes fit their content. Leave room for the toolbar on smaller
/// displays and let the form scroll when extra styles or log details appear.
struct SettingsPane<Content: View>: View {
  @ViewBuilder var content: Content

  var body: some View {
    Form { content }
      .formStyle(.grouped)
      .scrollBounceBehavior(.basedOnSize)
      .frame(maxHeight: 560)
      .fixedSize(horizontal: false, vertical: true)
  }
}
