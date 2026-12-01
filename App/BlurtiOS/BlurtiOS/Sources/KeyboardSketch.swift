import BlurtDesign
import BlurtiOSCore
import SwiftUI

/// A small drawing of the Blurt keyboard with the mic where `placement` puts
/// it, in the accent: in the bar above the keys, a pill at its trailing end; in the
/// bottom row, a key beside space. For the mic-placement tiles.
struct KeyboardSketch: View {
  /// The letter rows' key counts, as Apple's keyboard has them.
  private static let letterRows = [10, 9, 7]

  let placement: MicPlacement

  var body: some View {
    VStack(spacing: DesignTokens.Metrics.placementKeyGap) {
      bar
      ForEach(Array(Self.letterRows.enumerated()), id: \.offset) { _, count in
        HStack(spacing: DesignTokens.Metrics.placementKeyGap) {
          ForEach(0..<count, id: \.self) { _ in key(BlurtBrand.page) }
        }
      }
      bottomRow
    }
    .padding(DesignTokens.Metrics.placementKeyGap)
    .frame(height: DesignTokens.Metrics.placementPreviewHeight)
    .background(BlurtBrand.cardBorder, in: RoundedRectangle(cornerRadius: DesignTokens.Metrics.radiusButton))
    .accessibilityHidden(true)
  }

  /// The bar above the keys: empty, or the mic's pill at its trailing end.
  private var bar: some View {
    Capsule()
      .fill(placement == .bar ? BlurtBrand.accent : .clear)
      .frame(width: DesignTokens.Metrics.placementMicWidth, height: DesignTokens.Metrics.placementKeyHeight)
      .frame(maxWidth: .infinity, alignment: .trailing)
  }

  /// 123 · space · mic? · return.
  private var bottomRow: some View {
    HStack(spacing: DesignTokens.Metrics.placementKeyGap) {
      key(BlurtBrand.muted).frame(width: DesignTokens.Metrics.placementMicWidth)
      key(BlurtBrand.page)
      if placement == .row {
        key(BlurtBrand.accent).frame(width: DesignTokens.Metrics.placementMicWidth)
      }
      key(BlurtBrand.muted).frame(width: DesignTokens.Metrics.placementMicWidth)
    }
  }

  private func key(_ colour: Color) -> some View {
    RoundedRectangle(cornerRadius: DesignTokens.Metrics.placementKeyRadius)
      .fill(colour)
      .frame(maxWidth: .infinity)
      .frame(height: DesignTokens.Metrics.placementKeyHeight)
  }
}
