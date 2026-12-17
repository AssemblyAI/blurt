import BlurtDesign
import SwiftUI

struct DictationPreview: View {
  let text: String
  let metadata: Text
  var isSearchResult = false
  @Environment(\.dynamicTypeSize)
  private var typeSize

  var body: some View {
    VStack(alignment: .leading, spacing: DesignTokens.Metrics.appLineGap) {
      Text(text).lineLimit(isSearchResult || typeSize.isAccessibilitySize ? 2 : 1)
      metadata.font(.footnote).monospacedDigit().foregroundStyle(BlurtBrand.muted)
    }
    .frame(maxWidth: .infinity, minHeight: DesignTokens.Metrics.glyphHit, alignment: .leading)
    .fixedSize(horizontal: false, vertical: true)
    .contentShape(Rectangle())
  }
}
