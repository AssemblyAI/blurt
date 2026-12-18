import SwiftUI

struct SettingsButton: View {
  let action: () -> Void

  var body: some View {
    Button("Settings", systemImage: "gearshape", action: action)
      .keyboardShortcut(",", modifiers: .command)
  }
}
