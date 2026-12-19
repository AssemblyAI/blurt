import SwiftUI

/// One width for every icon in a list of labels, growing with the text size,
/// so their titles start on one edge (`WrappingLabelStyle`).
struct LabelIconColumn: View {
  let icon: LabelStyleConfiguration.Icon
  @ScaledMetric(relativeTo: .body)
  private var width = DesignTokens.Metrics.appLabelIconWidth

  var body: some View {
    icon.frame(width: width)
  }
}
