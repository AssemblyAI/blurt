import SwiftUI

/// An empty list's message, sized for this small panel: a glyph, a headline,
/// a callout hint — the scale of "Ready when you are", where the system's
/// `ContentUnavailableView` sets a full-window title.
struct EmptyListMessage: View {
  let title: String
  let systemImage: String
  let hint: String

  var body: some View {
    ContentUnavailableView {
      Label(title, systemImage: systemImage)
    } description: {
      if !hint.isEmpty {
        Text(hint)
      }
    }
    .controlSize(.small)
    .accessibilityElement(children: .combine)
  }
}
