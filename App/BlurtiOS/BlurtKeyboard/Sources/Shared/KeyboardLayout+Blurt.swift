import BlurtDesign
import KeyboardKit
import SwiftUI

extension KeyboardAction {
  /// A toolbar press follows the same press and release path as other actions.
  static let blurtEmoji = KeyboardAction.custom(named: "emoji")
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
  static func openingPage(for type: UIKeyboardType) -> Keyboard.KeyboardType {
    switch type {
    case .numbersAndPunctuation:
      .numeric

    case .numberPad, .decimalPad, .asciiCapableNumberPad:
      .numberPad

    default:
      .alphabetic
    }
  }

  /// Keep the standard actions, including the full space bar.
  static func blurt(for context: KeyboardContext, field: UIKeyboardType = .default) -> KeyboardLayout {
    var layout = Self.standard(for: context)
    // Route every emoji slot to Blurt's palette before KeyboardKit hides
    // its disabled switcher. Keep the full and floating iPad geometry.
    let isPhone = context.deviceType == .phone
    // The measured rows are portrait only. In landscape they cover
    // the host's results. The dedicated digit pad has no toolbar and
    // still needs room for the letters below each number.
    let useMeasuredRows = isPhone && (!context.interfaceOrientation.isLandscape || context.keyboardType == .numberPad)
    let configuration = useMeasuredRows ? KeyboardLayoutConfiguration.blurt : layout.configuration
    layout.itemRows = layout.itemRows.map { row in
      row.map { item in
        var item = item
        if item.action == .keyboardType(.emojis) { item.action = .blurtEmoji }
        if useMeasuredRows {
          item.size.height = configuration.rowHeight
          item.edgeInsets = configuration.buttonInsets
        }
        return item
      }
    }
    guard isPhone else {
      return layout
    }
    layout = KeyboardLayout(itemRows: layout.itemRows, configuration: configuration)
    // A globe or an unfamiliar row keeps its own positions.
    if let index = layout.itemRows.indices.last, !context.needsInputModeSwitchKey {
      layout.itemRows[index] = bottomRow(layout.itemRows[index], field: field, page: context.keyboardType)
    }
    return layout
  }

  private static func bottomRow(
    _ items: [KeyboardLayoutItem], field: UIKeyboardType, page: Keyboard.KeyboardType
  ) -> [KeyboardLayoutItem] {
    guard items.count >= 4, items[1].action == .blurtEmoji, case .primary = items.last?.action else {
      return items
    }
    var row = items
    if page == .numeric || page == .symbolic {
      row.remove(at: 1)
      row[0].size.width = .percentage(0.25)
      return row
    }
    row[0].size.width = .percentage(0.125)
    row[1].size.width = row[0].size.width
    switch (field, row.count) {
    case (.emailAddress, 6):
      row[3].size.width = .percentage(0.125)
      row[4].size.width = row[3].size.width

    case (.webSearch, 5):
      row[4].size.width = .percentage(0.175)

    case (.twitter, 4):
      row[3].action = .character("@")
      row[3].size.width = .percentage(0.125)
      row.append(row[3])
      row[4].action = .character("#")

    default:
      break
    }
    return row
  }
}
