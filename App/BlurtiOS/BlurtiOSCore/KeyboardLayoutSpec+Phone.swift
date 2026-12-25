import CoreFoundation
import UIKit

nonisolated extension KeyboardLayoutSpec {
  struct TrailingStyle {
    let searchPrimary: KeyItem
    let shortcutWidth: CGFloat
    let searchDotWidth: CGFloat
    let urlDomainWidth: KeyItem.Width
    let twitterTrailing: [KeyItem]
  }

  static func buildPhone(_ request: Request) -> Self {
    let useMeasured = !request.isLandscape || request.page == .numberPad
    let metrics =
      useMeasured
      ? Self.phonePortraitMetrics()
      : Self.phoneLandscapeMetrics()
    let rows = phoneRows(for: request, height: metrics.rowHeight)
    return Self(rows: rows, metrics: metrics, device: request.device)
  }

  private static func phoneRows(for request: Request, height: CGFloat) -> [KeyboardRow] {
    let bottom = phoneBottomRow(request)
    switch request.page {
    case .alphabetic:
      let upper = request.keyboardCase.isUppercased
      let r3 =
        [KeyItem(action: .shift, width: .inputMultiple(1.3), isModifier: true)]
        + chars("zxcvbnm", upper: upper)
        + [KeyItem(action: .backspace, width: .inputMultiple(1.3), isModifier: true)]
      return [
        KeyboardRow(items: chars("qwertyuiop", upper: upper), height: height),
        KeyboardRow(items: chars("asdfghjkl", upper: upper), height: height, isCenteredSubset: true),
        KeyboardRow(items: r3, height: height, usesSideGap: true),
        KeyboardRow(items: bottom, height: height),
      ]

    case .numeric:
      return phoneSymbolRows(
        row1: "1234567890", row2: "-/:;()$&@\"", toggle: .symbolic, bottom: bottom, height: height
      )

    case .symbolic:
      return phoneSymbolRows(
        row1: "[]{}#%^*+=", row2: "_\\|~<>€£¥•", toggle: .numeric, bottom: bottom, height: height
      )

    case .numberPad:
      return (0..<4).map { _ in KeyboardRow(items: [], height: height) }
    }
  }

  private static func phoneSymbolRows(
    row1: String, row2: String, toggle: KeyboardPage, bottom: [KeyItem], height: CGFloat
  ) -> [KeyboardRow] {
    let r3 =
      [KeyItem(action: .page(toggle), width: .percentage(0.13), isModifier: true)]
      + symbols(".,?!'")
      + [KeyItem(action: .backspace, width: .percentage(0.13), isModifier: true)]
    return [
      KeyboardRow(items: symbols(row1), height: height),
      KeyboardRow(items: symbols(row2), height: height),
      KeyboardRow(items: r3, height: height, usesSideGap: true),
      KeyboardRow(items: bottom, height: height),
    ]
  }

  /// Letter keys, in the case the keyboard is showing.
  static func chars(_ string: String, upper: Bool) -> [KeyItem] {
    symbols(upper ? string.uppercased() : string)
  }

  /// Digit and punctuation keys, which have no case.
  static func symbols(_ string: String) -> [KeyItem] {
    string.map { KeyItem(action: .character(String($0)), width: .input) }
  }

  private static func phoneBottomRow(_ request: Request) -> [KeyItem] {
    let switchAction: KeyboardAction = request.page == .alphabetic ? .page(.numeric) : .page(.alphabetic)
    let primary = KeyItem(action: .primary(request.returnKey), width: .percentage(0.25), isModifier: true)
    let trailingStyle = TrailingStyle(
      searchPrimary: KeyItem(action: .primary(request.returnKey), width: .percentage(0.175), isModifier: true),
      shortcutWidth: 0.125,
      searchDotWidth: 0.1,
      urlDomainWidth: .available,
      twitterTrailing: []
    )
    if request.needsGlobe {
      let globePrefix: [KeyItem] = [
        KeyItem(action: switchAction, width: .percentage(0.125), isModifier: true),
        KeyItem(action: .nextKeyboard, width: .percentage(0.125), isModifier: true),
      ]
      if request.page == .alphabetic {
        switch request.field {
        case .emailAddress, .URL, .webSearch, .twitter:
          return globePrefix + alphabeticTrailing(field: request.field, primary: primary, style: trailingStyle)

        default:
          return globePrefix
            + [
              KeyItem(action: .emoji, width: .percentage(0.125), isModifier: true),
              KeyItem(action: .space, width: .available),
              primary,
            ]
        }
      }
      return globePrefix + [KeyItem(action: .space, width: .available), primary]
    }
    // A field that starts on punctuation has a wide ABC key. The 123
    // page reached from an ordinary text field still includes Emoji.
    if request.field == .numbersAndPunctuation, request.page != .alphabetic {
      return [
        KeyItem(action: switchAction, width: .percentage(0.25), isModifier: true),
        KeyItem(action: .space, width: .available),
        primary,
      ]
    }
    let prefix: [KeyItem] = [
      KeyItem(action: switchAction, width: .percentage(0.125), isModifier: true),
      KeyItem(action: .emoji, width: .percentage(0.125), isModifier: true),
    ]
    if request.page != .alphabetic {
      return prefix + [KeyItem(action: .space, width: .available), primary]
    }
    return prefix + alphabeticTrailing(field: request.field, primary: primary, style: trailingStyle)
  }

  static func alphabeticTrailing(field: UIKeyboardType, primary: KeyItem, style: TrailingStyle) -> [KeyItem] {
    switch field {
    case .emailAddress:
      [
        KeyItem(action: .space, width: .available),
        KeyItem(action: .character("@"), width: .percentage(style.shortcutWidth)),
        KeyItem(action: .character("."), width: .percentage(style.shortcutWidth)),
        primary,
      ]

    case .URL:
      [
        KeyItem(action: .character("."), width: .available),
        KeyItem(action: .character("/"), width: .available),
        KeyItem(action: .urlDomain, width: style.urlDomainWidth),
        primary,
      ]

    case .webSearch:
      [
        KeyItem(action: .space, width: .available),
        KeyItem(action: .character("."), width: .percentage(style.searchDotWidth)),
        style.searchPrimary,
      ]

    case .twitter:
      [
        KeyItem(action: .space, width: .available),
        KeyItem(action: .character("@"), width: .percentage(style.shortcutWidth)),
        KeyItem(action: .character("#"), width: .percentage(style.shortcutWidth)),
      ] + style.twitterTrailing

    default:
      [KeyItem(action: .space, width: .available), primary]
    }
  }
}
