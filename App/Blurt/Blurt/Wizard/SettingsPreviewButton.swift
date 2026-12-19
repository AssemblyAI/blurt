import SwiftUI

struct SettingsPreviewButton: View {
  let title: String
  let isEnabled: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Label(title, systemImage: "play.circle")
        .labelStyle(.iconOnly)
        .imageScale(.large)
        .frame(width: 24, height: 24)
    }
    .buttonStyle(.borderless)
    .help(title)
    .disabled(!isEnabled)
  }
}
