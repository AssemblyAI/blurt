import BlurtDesign
import BlurtiOSCore
import SwiftUI

/// The two places the keyboard's mic can go, side by side as tiles — a
/// drawing of the keyboard, the name, a line — the chosen one outlined in
/// the accent with a check. Writes the App Group's setting
/// (`SharedStore.micPlacement`), which the keyboard reads the next time it
/// comes up. In onboarding and in Settings.
struct MicPlacementPicker: View {
  @AppStorage private var raw: String

  private var selected: MicPlacement { MicPlacement(rawValue: raw) ?? .fallback }

  var body: some View {
    HStack(alignment: .top, spacing: DesignTokens.Metrics.appStackGap) {
      ForEach(MicPlacement.allCases) { placement in
        tile(placement)
      }
    }
  }

  /// Bound to the store's suite: the App Group the keyboard reads.
  init(store: SharedStore) {
    _raw = AppStorage(wrappedValue: MicPlacement.fallback.rawValue, BlurtShared.Key.micPlacement, store: store.defaults)
  }

  private func tile(_ placement: MicPlacement) -> some View {
    let chosen = placement == selected
    return Button {
      raw = placement.rawValue
    } label: {
      VStack(alignment: .leading, spacing: DesignTokens.Metrics.appLineGap) {
        KeyboardSketch(placement: placement)
        HStack(alignment: .firstTextBaseline) {
          Text(placement.title)
            .bodyFont(DesignTokens.Typography.sizeCaption, bold: true)
            .foregroundStyle(BlurtBrand.text)
          Spacer(minLength: 0)
          Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
            .foregroundStyle(chosen ? BlurtBrand.accent : BlurtBrand.cardBorder)
            .accessibilityHidden(true)
        }
        Text(placement.detail)
          .bodyFont(DesignTokens.Typography.sizeCaption)
          .foregroundStyle(BlurtBrand.muted)
          .fixedSize(horizontal: false, vertical: true)
      }
      .padding(DesignTokens.Metrics.appStackGap)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(BlurtBrand.cardFill, in: RoundedRectangle(cornerRadius: DesignTokens.Metrics.cardRadius))
      .overlay(
        RoundedRectangle(cornerRadius: DesignTokens.Metrics.cardRadius)
          .strokeBorder(
            chosen ? BlurtBrand.accent : BlurtBrand.cardBorder,
            lineWidth: chosen ? DesignTokens.Metrics.placementSelectedBorder : DesignTokens.Metrics.cardBorder
          )
      )
      .contentShape(RoundedRectangle(cornerRadius: DesignTokens.Metrics.cardRadius))
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Mic: \(placement.title)")
    .accessibilityHint(placement.detail)
    .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
    .accessibilityIdentifier("mic-placement-\(placement.rawValue)")
  }
}
