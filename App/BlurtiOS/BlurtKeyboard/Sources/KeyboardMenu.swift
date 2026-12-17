import BlurtDesign
import BlurtiOSCore
import SwiftUI

/// Occupies the keyboard itself so the menu never obscures the host field.
struct KeyboardMenu: View {
  @Environment(\.dynamicTypeSize)
  private var typeSize
  let model: KeyboardModel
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
    .environment(\.colorScheme, scheme)
    .overlay(alignment: .topLeading) {
      KeyboardMenuButton(scheme: scheme, closing: true, action: dismiss)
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
        Button("Back", action: model.toggleStylePicker)
          .lineLimit(1)
          .fixedSize()
          .frame(minWidth: DesignTokens.Metrics.glyphHit, minHeight: DesignTokens.Metrics.glyphHit)
          .contentShape(Rectangle())
      } else {
        Color.clear.frame(width: DesignTokens.Metrics.glyphHit)
      }
    }
    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    .frame(height: DesignTokens.Metrics.voicebarHeight)
  }

  private var actions: some View {
    VStack(spacing: 0) {
      if model.hasFullAccess {
        row("Add Key Term", symbol: "plus") {
          close()
          model.beginAddingTerm()
        }
        Divider()
        if model.canChooseStyle {
          row("Writing Style", symbol: "textformat", value: model.styleMenu?.active.name) {
            model.toggleStylePicker()
          }
          Divider()
        }
      }
      #if DEBUG
        row("Open Blurt", symbol: "arrow.up.right.square") {
          close()
          if let url = URL(string: "blurt://home") { model.openApp(url: url) }
        }
      #else
        if !model.hasFullAccess {
          Text(VoiceNotice.Copy.fullAccess)
            .multilineTextAlignment(.center)
            .padding()
        }
      #endif
    }
    .background(
      Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: DesignTokens.Metrics.termPad)
    )
    .padding(.vertical, DesignTokens.Metrics.keyGap)
  }

  private func dismiss() {
    if model.showsStylePicker { model.toggleStylePicker() }
    close()
  }

  private func row(_ title: String, symbol: String, value: String? = nil, action: @escaping () -> Void) -> some View {
    Button(action: action) {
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
        if let value {
          if !typeSize.isAccessibilitySize {
            Text(value).lineLimit(1)
          }
          Image(systemName: "chevron.forward")
            .font(.caption.bold()).foregroundStyle(.secondary).accessibilityHidden(true)
        }
      }
      .padding(.vertical, typeSize.isAccessibilitySize ? DesignTokens.Metrics.keyGap : 0)
      .padding(.horizontal, DesignTokens.Metrics.termPad)
      .frame(minHeight: DesignTokens.Metrics.glyphHit)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(title)
    .accessibilityValue(value ?? "")
  }
}
