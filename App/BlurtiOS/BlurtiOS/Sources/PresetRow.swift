import BlurtDesign
import BlurtiOSCore
import SwiftUI

/// A preset: its icon, name and a line of what it does; tap to add it.
struct PresetRow: View {
  let preset: StylePreset
  let isAdded: Bool
  let isFull: Bool
  let add: () -> Void
  @Environment(\.dynamicTypeSize)
  private var dynamicTypeSize

  var body: some View {
    // Icon, words and Add across the row; at an accessibility text size,
    // where that leaves the words a few letters a line, one over the other.
    let row =
      dynamicTypeSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: DesignTokens.Metrics.appLineGap))
      : AnyLayout(HStackLayout(spacing: DesignTokens.Metrics.appStackGap))
    Button(action: add) {
      row {
        Image(systemName: preset.symbol)
          .frame(width: DesignTokens.Metrics.termHeight)
          .foregroundStyle(.tint)
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: DesignTokens.Metrics.appLineGap) {
          Text(preset.name).foregroundStyle(.primary)
          Text(preset.summary)
            .font(.subheadline)
            .foregroundStyle(BlurtBrand.muted)
            .fixedSize(horizontal: false, vertical: true)
        }
        if !dynamicTypeSize.isAccessibilitySize { Spacer() }
        if isAdded {
          Text("Added").font(.subheadline).foregroundStyle(BlurtBrand.muted)
        } else {
          Label("Add", systemImage: "plus.circle").labelStyle(.iconOnly).foregroundStyle(.tint)
        }
      }
      .frame(maxWidth: .infinity, minHeight: DesignTokens.Metrics.glyphHit, alignment: .leading)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(isAdded || isFull)
    .accessibilityLabel(isAdded ? "\(preset.name), added" : "Add \(preset.name)")
    // The label names the action; what the preset does follows it.
    .accessibilityHint(preset.instructions)
  }
}
