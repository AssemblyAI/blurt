import BlurtDesign
import BlurtiOSCore
import SwiftUI
import UIKit

/// A small drawing of the Blurt keyboard with the mic where `placement` puts
/// it, in the accent: in the bar above the keys, a pill at its trailing end; in the
/// bottom row, a key beside space — after it on an iPhone, before it on an iPad,
/// as the keyboard has it (`KeyboardLayout.blurt`). For the mic-placement tiles.
struct KeyboardSketch: View {
  /// The letter rows' key counts, as Apple's keyboard has them.
  private static let letterRows = [10, 9, 7]
  /// The iPad's keyboard has the mic left of space, where Apple's has its own.
  private static let micBeforeSpace = UIDevice.current.userInterfaceIdiom == .pad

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

  /// 123 · space · mic? · return, or 123 · mic? · space · return on an iPad.
  private var bottomRow: some View {
    HStack(spacing: DesignTokens.Metrics.placementKeyGap) {
      key(BlurtBrand.muted).frame(width: DesignTokens.Metrics.placementMicWidth)
      if Self.micBeforeSpace { mic }
      key(BlurtBrand.page)
      if !Self.micBeforeSpace { mic }
      key(BlurtBrand.muted).frame(width: DesignTokens.Metrics.placementMicWidth)
    }
  }

  @ViewBuilder private var mic: some View {
    if placement == .row {
      key(BlurtBrand.accent).frame(width: DesignTokens.Metrics.placementMicWidth)
    }
  }

  private func key(_ colour: Color) -> some View {
    RoundedRectangle(cornerRadius: DesignTokens.Metrics.placementKeyRadius)
      .fill(colour)
      .frame(maxWidth: .infinity)
      .frame(height: DesignTokens.Metrics.placementKeyHeight)
  }
}
