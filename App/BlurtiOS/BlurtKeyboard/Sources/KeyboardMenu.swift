import BlurtDesign
import BlurtiOSCore
import SwiftUI

/// Occupies the keyboard itself so the menu never obscures the host field.
struct KeyboardMenu: View {
  @Environment(\.dynamicTypeSize)
  private var typeSize
  let model: KeyboardModel
  let state: KeyboardState
  let scheme: ColorScheme
  let close: () -> Void

  var body: some View {
    VStack(spacing: 0) {
      header
      Group {
        if model.showsStylePicker, let menu = model.styleMenu {
          StylePicker(menu: menu, scheme: scheme) { id in
            model.chooseStyle(id)
            close()
          }
        } else {
          ViewThatFits(in: .vertical) {
            actions
            ScrollView { actions }
          }
        }
      }
      .frame(maxHeight: .infinity)
    }
    .padding(.horizontal, DesignTokens.Metrics.styleChipPad)
    .foregroundStyle(Color.primary)
    .overlay(alignment: .topLeading) {
      if model.showsStylePicker {
        KeyboardMenuButton(scheme: scheme, control: .back, action: model.toggleStylePicker)
      } else {
        KeyboardMenuButton(scheme: scheme, control: .close, action: dismiss)
      }
    }
    .accessibilityAction(.escape, dismiss)
  }

  private var header: some View {
    HStack(spacing: DesignTokens.Metrics.keyGap) {
      Color.clear.frame(width: DesignTokens.Metrics.glyphHit)
      Text(model.showsStylePicker ? "Writing Style" : "Blurt")
        .font(.headline)
        .accessibilityAddTraits(.isHeader)
        .lineLimit(2)
        .minimumScaleFactor(0.7)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
      if model.showsStylePicker {
        GlyphKey(
          symbol: "xmark",
          tint: BlurtTint.legend(scheme),
          label: "Close menu",
          fill: BlurtTint.field(scheme),
          action: dismiss
        )
      } else {
        Color.clear.frame(width: DesignTokens.Metrics.glyphHit)
      }
    }
    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    .frame(height: DesignTokens.Metrics.voicebarHeight)
  }

  private var actions: some View {
    VStack(spacing: 0) {
      if state.device == .phoneDuo {
        Button {
          state.toggleSplit(store: model.store)
          close()
        } label: {
          row(
            "Split Keyboard",
            symbol: "rectangle.split.2x1",
            value: state.isSplitEnabled ? "Split" : "Full"
          )
        }
        .accessibilityIdentifier("blurt-menu-split")
        Divider()
      }
      if model.canChooseStyle {
        Button(action: model.toggleStylePicker) {
          row("Writing Style", symbol: "textformat", value: model.styleMenu?.active.name)
        }
        Divider()
      }
      appLink("Words", symbol: "book.closed", url: BlurtShared.wordsURL)
      Divider()
      appLink("Settings", symbol: "gearshape", url: BlurtShared.settingsURL)
    }
    .buttonStyle(.plain)
    .background(
      Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: DesignTokens.Metrics.termPad)
    )
    .padding(.vertical, DesignTokens.Metrics.keyGap)
  }

  private func dismiss() {
    if model.showsStylePicker { model.toggleStylePicker() }
    close()
  }

  @ViewBuilder
  private func appLink(_ title: String, symbol: String, url: URL?) -> some View {
    if let url {
      Link(destination: url) {
        row(title, symbol: symbol)
      }
      .accessibilityIdentifier("blurt-menu-\(title)")
      .accessibilityHint("Opens \(title) in Blurt.")
    }
  }

  private func row(_ title: String, symbol: String, value: String? = nil) -> some View {
    HStack(spacing: DesignTokens.Metrics.styleChipPad) {
      Image(systemName: symbol)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .frame(width: DesignTokens.Typography.sizeGlyph)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 0) {
        Text(title)
        if typeSize.isAccessibilitySize, let value {
          Text(value).font(.subheadline)
        }
      }
      .layoutPriority(1)
      Spacer(minLength: 0)
      if let value, !typeSize.isAccessibilitySize {
        Text(value).lineLimit(1)
      }
      Image(systemName: value == nil ? "arrow.up.right" : "chevron.forward")
        .font(.caption.bold()).foregroundStyle(.secondary).accessibilityHidden(true)
    }
    .padding(.vertical, typeSize.isAccessibilitySize ? DesignTokens.Metrics.keyGap : 0)
    .padding(.horizontal, DesignTokens.Metrics.termPad)
    .frame(minHeight: DesignTokens.Metrics.glyphHit)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
    .accessibilityLabel(title)
    .accessibilityValue(value ?? "")
  }
}
