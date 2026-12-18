import BlurtDesign
import KeyboardKit
import SwiftUI

extension KeyboardAction {
  /// A toolbar press follows the same press and release path as other actions.
  static let blurtMic = KeyboardAction.custom(named: "blurt-mic")
}

extension KeyboardLayoutConfiguration {
  private static var hostBottom: CGFloat {
    if #available(iOS 26, *) {
      return DesignTokens.Metrics.marginGlassHost
    }
    return 0
  }

  /// Apple's keyboard's own numbers, as the probe measured them off the
  /// iPhone (`Design/apple-geometry-*.json`, DESIGN.md › Apple's geometry),
  /// in KeyboardKit's terms: a row is a cap and the gap under it, a cell is
  /// the cap and half a gap each side, and the keyboard's edges are what is
  /// left of the margins past those half gaps. `scripts/keyboard-parity.sh`
  /// reads the result back against Apple's keyboard on the same simulator.
  static let blurt = KeyboardLayoutConfiguration(
    edgeInsets: EdgeInsets(
      top: DesignTokens.Metrics.marginVertical - DesignTokens.Metrics.rowGap / 2,
      leading: DesignTokens.Metrics.marginSide - DesignTokens.Metrics.keyGap / 2,
      bottom: DesignTokens.Metrics.marginBottomKeys - hostBottom - DesignTokens.Metrics.rowGap / 2,
      trailing: DesignTokens.Metrics.marginSide - DesignTokens.Metrics.keyGap / 2
    ),
    buttonCornerRadius: DesignTokens.Metrics.keyRadius,
    buttonInsets: EdgeInsets(
      top: DesignTokens.Metrics.rowGap / 2,
      leading: DesignTokens.Metrics.keyGap / 2,
      bottom: DesignTokens.Metrics.rowGap / 2,
      trailing: DesignTokens.Metrics.keyGap / 2
    ),
    rowHeight: DesignTokens.Metrics.keyHeight + DesignTokens.Metrics.rowGap
  )
}

extension KeyboardLayout {
  /// Reset a manually selected secondary page on appearance. Keep the
  /// host's dedicated phone, decimal and number pads.
  static func openingPage(for type: Keyboard.KeyboardType) -> Keyboard.KeyboardType {
    type == .numeric || type == .symbolic ? .alphabetic : type
  }

  /// Keep the standard actions, including the full space bar.
  static func blurt(for context: KeyboardContext) -> KeyboardLayout {
    let standard = Self.standard(for: context)
    // Only the iPhone was measured. Keep KeyboardKit's full and floating
    // iPad layouts intact, including their orientation-specific row sizes.
    guard context.deviceType == .phone else {
      return standard
    }
    let configuration = KeyboardLayoutConfiguration.blurt
    // The standard rows at Apple's cell height and insets, under Apple's
    // edges: the configuration a layout is built with is what its items carry.
    var layout = KeyboardLayout(
      itemRows: standard.itemRows.map { row in
        row.map { item in
          var item = item
          item.size.height = configuration.rowHeight
          item.edgeInsets = configuration.buttonInsets
          return item
        }
      },
      configuration: configuration
    )
    // Balance ABC and Return on either side of Space. An in-row globe or
    // a host-specific extra key keeps KeyboardKit's own width allocation.
    if let bottom = layout.itemRows.last, !context.needsInputModeSwitchKey,
      let page = bottom.firstIndex(where: { item in
        item.action.isAlphabeticKeyboardTypeAction || item.action == .keyboardType(.numeric)
      }),
      bottom.contains(where: { $0.action == .space }),
      let enter = bottom.last, case .primary = enter.action
    {
      layout.itemRows[layout.itemRows.count - 1][page].size.width = enter.size.width
    }
    return layout
  }
}
