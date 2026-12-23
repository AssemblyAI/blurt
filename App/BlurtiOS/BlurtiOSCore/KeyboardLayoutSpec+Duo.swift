import CoreFoundation
import UIKit

nonisolated extension KeyboardLayoutSpec {
  private struct SymbolPage {
    let row1Left: String
    let row1Right: String
    let row2Left: String
    let row2Right: String
    let toggle: KeyboardPage
  }

  /// Split keyboard metrics for an unfolded iPhone Duo (669 × 951 pt).
  /// Caps stay near the outer edges with an open center gap for thumb typing.
  package static func duoSplitMetrics(isLandscape: Bool, divisionWidth: CGFloat = 0) -> KeyboardLayoutMetrics {
    let keyGap: CGFloat = 6
    let rowGap: CGFloat = isLandscape ? 8 : 11
    let keyHeight: CGFloat = isLandscape ? 36 : 43
    let marginSide: CGFloat = 6.5
    let marginVertical: CGFloat = isLandscape ? 6 : 8.667
    let marginBottom: CGFloat = isLandscape ? 4 : 3
    let minGap = max(isLandscape ? 120 : 72, divisionWidth)
    let maxHalf: CGFloat = isLandscape ? 340 : 310
    return KeyboardLayoutMetrics(
      rowHeight: keyHeight + rowGap,
      keyGap: keyGap,
      rowGap: rowGap,
      cornerRadius: isLandscape ? 7 : 8,
      edgeInsets: KeyboardLayoutMetrics.EdgeInsets(
        top: marginVertical - rowGap / 2,
        leading: marginSide - keyGap / 2,
        bottom: marginBottom,
        trailing: marginSide - keyGap / 2
      ),
      splitGap: minGap,
      maxSplitHalfWidth: maxHalf
    )
  }

  static func buildDuoSplit(_ request: Request) -> Self {
    let metrics = Self.duoSplitMetrics(isLandscape: request.isLandscape, divisionWidth: request.divisionWidth)
    let rows = duoRows(for: request, height: metrics.rowHeight)
    return Self(rows: rows, metrics: metrics, device: .phoneDuo)
  }

  private static func duoRows(for request: Request, height: CGFloat) -> [KeyboardRow] {
    let (bottomLeft, bottomRight) = duoBottomHalves(request)
    let bottomRow = KeyboardRow(items: bottomLeft + bottomRight, height: height, splitIndex: bottomLeft.count)
    switch request.page {
    case .alphabetic:
      let upper = request.keyboardCase.isUppercased
      let r1 = duoChars("qwert", upper: upper) + duoChars("yuiop", upper: upper)
      let r2 = duoChars("asdfg", upper: upper) + duoChars("hjkl", upper: upper)
      let r3Left =
        [KeyItem(action: .shift, width: .inputMultiple(1.2), isModifier: true)]
        + duoChars("zxcv", upper: upper)
      let r3Right =
        duoChars("bnm", upper: upper)
        + [KeyItem(action: .backspace, width: .inputMultiple(1.5), isModifier: true)]
      return [
        KeyboardRow(items: r1, height: height, splitIndex: 5),
        KeyboardRow(items: r2, height: height, splitIndex: 5),
        KeyboardRow(items: r3Left + r3Right, height: height, splitIndex: r3Left.count),
        bottomRow,
      ]

    case .numeric:
      return duoSymbolRows(
        SymbolPage(row1Left: "12345", row1Right: "67890", row2Left: "-/:;(", row2Right: ")$&@\"", toggle: .symbolic),
        bottomRow: bottomRow,
        height: height
      )

    case .symbolic:
      return duoSymbolRows(
        SymbolPage(row1Left: "[]{}#", row1Right: "%^*+=", row2Left: "_\\|~<", row2Right: ">€£¥•", toggle: .numeric),
        bottomRow: bottomRow,
        height: height
      )

    case .numberPad:
      return (0..<4).map { _ in KeyboardRow(items: [], height: height) }
    }
  }

  private static func duoSymbolRows(_ page: SymbolPage, bottomRow: KeyboardRow, height: CGFloat) -> [KeyboardRow] {
    let r1 = duoChars(page.row1Left, upper: false) + duoChars(page.row1Right, upper: false)
    let r2 = duoChars(page.row2Left, upper: false) + duoChars(page.row2Right, upper: false)
    let r3Left =
      [KeyItem(action: .page(page.toggle), width: .inputMultiple(1.4), isModifier: true)]
      + duoChars(".,?", upper: false)
    let r3Right =
      duoChars("!'", upper: false)
      + [KeyItem(action: .backspace, width: .inputMultiple(1.5), isModifier: true)]
    return [
      KeyboardRow(items: r1, height: height, splitIndex: 5),
      KeyboardRow(items: r2, height: height, splitIndex: 5),
      KeyboardRow(items: r3Left + r3Right, height: height, splitIndex: r3Left.count),
      bottomRow,
    ]
  }

  private static func duoChars(_ string: String, upper: Bool) -> [KeyItem] {
    string.map { character in
      let value = upper ? String(character).uppercased() : String(character)
      return KeyItem(action: .character(value), width: .input)
    }
  }

  private static func duoBottomHalves(_ request: Request) -> (left: [KeyItem], right: [KeyItem]) {
    let switchAction: KeyboardAction = request.page == .alphabetic ? .page(.numeric) : .page(.alphabetic)
    var left: [KeyItem] = [KeyItem(action: switchAction, width: .percentage(0.28), isModifier: true)]
    if request.needsGlobe {
      left.append(KeyItem(action: .nextKeyboard, width: .percentage(0.22), isModifier: true))
    }
    if request.page == .alphabetic || !request.needsGlobe {
      left.append(KeyItem(action: .emoji, width: .percentage(0.22), isModifier: true))
    }
    left.append(KeyItem(action: .space, width: .available))

    let primary = KeyItem(action: .primary(request.returnKey), width: .percentage(0.42), isModifier: true)
    let right: [KeyItem] =
      if request.page == .alphabetic {
        duoAlphabeticRight(field: request.field, primary: primary)
      } else {
        [KeyItem(action: .space, width: .available), primary]
      }
    return (left, right)
  }

  private static func duoAlphabeticRight(field: UIKeyboardType, primary: KeyItem) -> [KeyItem] {
    switch field {
    case .emailAddress:
      [
        KeyItem(action: .space, width: .available),
        KeyItem(action: .character("@"), width: .percentage(0.2)),
        KeyItem(action: .character("."), width: .percentage(0.2)),
        primary,
      ]

    case .URL:
      [
        KeyItem(action: .character("."), width: .available),
        KeyItem(action: .character("/"), width: .available),
        KeyItem(action: .urlDomain, width: .percentage(0.28)),
        primary,
      ]

    case .webSearch:
      [
        KeyItem(action: .space, width: .available),
        KeyItem(action: .character("."), width: .percentage(0.2)),
        primary,
      ]

    case .twitter:
      [
        KeyItem(action: .space, width: .available),
        KeyItem(action: .character("@"), width: .percentage(0.22)),
        KeyItem(action: .character("#"), width: .percentage(0.22)),
        primary,
      ]

    default:
      [KeyItem(action: .space, width: .available), primary]
    }
  }
}
