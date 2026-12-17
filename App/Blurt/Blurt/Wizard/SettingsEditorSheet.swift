import SwiftUI

/// The key, style and shortcut sheets keep the same margins and title hierarchy.
struct SettingsEditorSheet<Content: View>: View {
  let title: Text
  let explanation: Text
  @ViewBuilder let content: Content

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      VStack(alignment: .leading, spacing: 6) {
        title.font(.headline)
        explanation
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      content
    }
    .padding(20)
    .frame(width: 420)
  }
}
