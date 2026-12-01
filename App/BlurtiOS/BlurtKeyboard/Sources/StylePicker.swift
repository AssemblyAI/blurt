import BlurtDesign
import BlurtiOSCore
import KeyboardKit
import SwiftUI

/// The bar as a row of styles, opened from the style chip (`StyleKey`): ×
/// to close, then Default and each of the app's styles, the active one a pill
/// in a key's colours and the rest bare. A tap picks one for every dictation
/// from the next on — the same choice as the app's own style chips — and
/// closes the row. The row scrolls when the names outrun the bar.
struct StylePicker: View {
  var model: BlurtiOSCore.KeyboardModel
  @EnvironmentObject private var keyboardContext: KeyboardContext

  var body: some View {
    let scheme = keyboardContext.colorScheme
    let menu = model.styleMenu
    HStack(spacing: 0) {
      GlyphKey(
        symbol: "xmark",
        tint: BlurtTint.legend(scheme).opacity(DesignTokens.Metrics.opacityTermCancel),
        label: "Close styles"
      ) {
        model.toggleStylePicker()
      }
      // A plain row while the names fit; a scrolling one, opened on the
      // active style, once they outrun the bar.
      ViewThatFits(in: .horizontal) {
        options(menu, scheme: scheme)
          .frame(maxWidth: .infinity, alignment: .leading)
        ScrollViewReader { scroller in
          ScrollView(.horizontal, showsIndicators: false) {
            options(menu, scheme: scheme)
          }
          .crispScrollEdges()
          .onAppear { if let id = menu?.activeID { scroller.scrollTo(id, anchor: .center) } }
        }
      }
    }
    .padding(.horizontal, DesignTokens.Metrics.termInset)
  }

  /// Default and each style, in a row.
  private func options(_ menu: StyleMenu?, scheme: ColorScheme) -> some View {
    HStack(spacing: DesignTokens.Metrics.styleRowGap) {
      ForEach(menu?.items ?? []) { item in
        option(item, active: item.id == menu?.activeID, scheme: scheme)
      }
    }
    .padding(.trailing, DesignTokens.Metrics.addtermInset)
  }

  /// One style: its name, a lit pill with a check in the signal green while it
  /// is the active one.
  private func option(_ item: StyleMenu.Item, active: Bool, scheme: ColorScheme) -> some View {
    Button {
      model.chooseStyle(item.id)
    } label: {
      HStack(spacing: DesignTokens.Metrics.styleChipGap) {
        if active {
          Image(systemName: "checkmark")
            .font(.system(size: DesignTokens.Typography.sizeStyleIcon, weight: DesignTokens.Typography.weightStyleIcon))
            .foregroundStyle(BlurtTint.signal(scheme))
            .accessibilityHidden(true)
        }
        Text(item.name)
          .font(
            .system(
              size: DesignTokens.Typography.sizeStyle,
              weight: active ? DesignTokens.Typography.weightStyle : DesignTokens.Typography.weightTerm
            )
          )
          .foregroundStyle(BlurtTint.legend(scheme))
          .lineLimit(1)
      }
      .styleChip(lit: active, scheme: scheme)
    }
    .buttonStyle(KeyPressStyle())
    .accessibilityLabel(item.name)
    .accessibilityAddTraits(active ? .isSelected : [])
    .accessibilityIdentifier("blurt-style-option")
  }
}
