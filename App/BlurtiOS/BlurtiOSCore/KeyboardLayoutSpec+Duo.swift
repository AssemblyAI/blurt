import CoreFoundation
import UIKit

nonisolated extension KeyboardLayoutSpec {
  private struct SplitGrid {
    let row1: [KeyItem]
    let row2: [KeyItem]
    let row3Left: [KeyItem]
    let row3Right: [KeyItem]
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
    let grid: SplitGrid
    switch request.page {
    case .alphabetic:
      let upper = request.keyboardCase.isUppercased
      grid = SplitGrid(
        row1: chars("qwertyuiop", upper: upper),
        row2: chars("asdfghjkl", upper: upper),
        row3Left: [KeyItem(action: .shift, width: .inputMultiple(1.2), isModifier: true)]
          + chars("zxcv", upper: upper),
        row3Right: chars("bnm", upper: upper)
      )

    case .numeric:
      grid = symbolGrid(row1: "1234567890", row2: "-/:;()$&@\"", toggle: .symbolic)

    case .symbolic:
      grid = symbolGrid(row1: "[]{}#%^*+=", row2: "_\\|~<>€£¥•", toggle: .numeric)

    case .numberPad:
      return (0..<4).map { _ in KeyboardRow(items: [], height: height) }
    }
    let r3Right = grid.row3Right + [KeyItem(action: .backspace, width: .inputMultiple(1.5), isModifier: true)]
    return [
      KeyboardRow(items: grid.row1, height: height, splitIndex: 5),
      KeyboardRow(items: grid.row2, height: height, splitIndex: 5),
      KeyboardRow(items: grid.row3Left + r3Right, height: height, splitIndex: grid.row3Left.count),
      bottomRow,
    ]
  }

  private static func symbolGrid(row1: String, row2: String, toggle: KeyboardPage) -> SplitGrid {
    SplitGrid(
      row1: chars(row1, upper: false),
      row2: chars(row2, upper: false),
      row3Left: [KeyItem(action: .page(toggle), width: .inputMultiple(1.4), isModifier: true)]
        + chars(".,?", upper: false),
      row3Right: chars("!'", upper: false)
    )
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
        alphabeticTrailing(
          field: request.field,
          primary: primary,
          style: TrailingStyle(
            searchPrimary: primary,
            shortcutWidth: 0.2,
            searchDotWidth: 0.2,
            urlDomainWidth: .percentage(0.28),
            twitterTrailing: [primary]
          )
        )
      } else {
        [KeyItem(action: .space, width: .available), primary]
      }
    return (left, right)
  }
}
