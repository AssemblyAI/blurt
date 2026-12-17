import BlurtDesign
import SwiftUI

/// A style: tap to use it; its pencil (a style of the user's own) edits it.
struct StyleRow: View {
  let name: String
  let detail: String
  let isActive: Bool
  let edit: (() -> Void)?
  let activate: () -> Void
  var body: some View {
    HStack(spacing: DesignTokens.Metrics.appStackGap) {
      Button(action: activate) {
        HStack {
          VStack(alignment: .leading, spacing: DesignTokens.Metrics.appLineGap) {
            Text(name).foregroundStyle(.primary)
            Text(detail)
              .font(.subheadline)
              .foregroundStyle(BlurtBrand.muted)
              .fixedSize(horizontal: false, vertical: true)
          }
          Spacer()
          // Decoration: the button carries the active style as its selected trait.
          if isActive { Image(systemName: "checkmark").foregroundStyle(.tint).accessibilityHidden(true) }
        }
        .frame(minHeight: DesignTokens.Metrics.glyphHit)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityAddTraits(isActive ? .isSelected : [])
      if let edit {
        Button(action: edit) {
          Label("Edit", systemImage: "pencil")
            .labelStyle(.iconOnly)
            .frame(width: DesignTokens.Metrics.glyphHit, height: DesignTokens.Metrics.glyphHit)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Edit \(name)")
      }
    }
  }
}
