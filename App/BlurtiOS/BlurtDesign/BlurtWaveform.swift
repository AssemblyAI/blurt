package import SwiftUI

/// A compact mark for the empty state. The live keyboard uses the Mac meter geometry.
package struct BlurtWaveform: View {
  private let bars: [CGFloat] = [0.22, 0.46, 0.78, 0.52, 1, 0.72, 0.88, 0.42, 0.24]

  package var body: some View {
    GeometryReader { geometry in
      let pitch = geometry.size.width / CGFloat(bars.count)
      HStack(spacing: 0) {
        ForEach(bars.indices, id: \.self) { index in
          Capsule()
            .frame(width: pitch * 0.58, height: geometry.size.height * bars[index])  // literal-ok: bar ratio
            .frame(width: pitch)
        }
      }
      .frame(maxHeight: .infinity)
    }
    .aspectRatio(DesignTokens.Metrics.waveformWidth / DesignTokens.Metrics.waveformHeight, contentMode: .fit)
    .accessibilityHidden(true)
  }

  package init() {
    // Both targets can use the same fixed mark without configuring a meter.
  }
}
