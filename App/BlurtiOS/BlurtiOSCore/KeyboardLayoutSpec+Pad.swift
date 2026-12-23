import CoreFoundation

nonisolated extension KeyboardLayoutSpec {
  private struct PadRowContent {
    let row1: [KeyItem]
    let row2Left: KeyboardAction
    let row2: [KeyItem]
    let row3Edge: KeyboardAction
    let row3: [KeyItem]
  }

  /// Standard 11-inch / 10.9-inch iPad keyboard (4 rows, dual-legend flick keys, Tab, Caps Lock, Dismiss).
  static func buildPad(_ request: Request) -> Self {
    let glass = request.isGlass
    let landscape = request.isLandscape
    let rowHeight: CGFloat = landscape ? (glass ? 85.75 : 76) : 64.5
    // The host already leaves 25 pt below the keyboard. Include half a
    // row gap in the measured 28 pt portrait and 31 pt landscape margins.
    let metrics = padMetrics(
      rowHeight: rowHeight,
      keyGap: glass ? (landscape ? 14 : 10) : (landscape ? 11 : 8),
      rowGap: glass ? (landscape ? 12 : 9) : (landscape ? 10 : 8.5),
      marginSide: glass ? (landscape ? 15 : 9) : (landscape ? 10 : 6),
      isGlass: glass,
      bottom: glass ? (landscape ? 0 : -1.5) : 6
    )
    if request.page == .numberPad {
      return emptyPadSpec(metrics: metrics, device: .pad)
    }
    let content = padContent(for: request)
    let rows = assemblePadRows(content, request: request, rowHeight: rowHeight)
    return Self(rows: rows, metrics: metrics, device: .pad)
  }

  /// Large 12.9"/13" iPad Pro keyboard (5 rows: compact number row + 4 full rows).
  static func buildPadPro(_ request: Request) -> Self {
    let rowHeight: CGFloat = request.isLandscape ? 78 : 68
    let compactHeight: CGFloat = request.isLandscape ? 60 : 52.5
    let metrics = padMetrics(
      rowHeight: rowHeight,
      keyGap: request.isLandscape ? 10 : 8,
      rowGap: request.isLandscape ? 10 : 8,
      marginSide: request.isLandscape ? 8 : 5,
      isGlass: request.isGlass
    )
    if request.page == .numberPad {
      return emptyPadSpec(metrics: metrics, device: .padPro)
    }
    let rows = padProRows(request, rowHeight: rowHeight, compactHeight: compactHeight)
    return Self(rows: rows, metrics: metrics, device: .padPro)
  }

  private static func padMetrics(
    rowHeight: CGFloat, keyGap: CGFloat, rowGap: CGFloat, marginSide: CGFloat, isGlass: Bool, bottom: CGFloat = 6
  ) -> KeyboardLayoutMetrics {
    KeyboardLayoutMetrics(
      rowHeight: rowHeight,
      keyGap: keyGap,
      rowGap: rowGap,
      cornerRadius: isGlass ? 8 : 6,
      edgeInsets: KeyboardLayoutMetrics.EdgeInsets(
        top: 6,
        leading: marginSide - keyGap / 2,
        bottom: bottom,
        trailing: marginSide - keyGap / 2
      ),
      isGlass: isGlass
    )
  }

  private static func emptyPadSpec(metrics: KeyboardLayoutMetrics, device: KeyboardDevice) -> Self {
    Self(rows: (0..<4).map { _ in KeyboardRow(items: [], height: metrics.rowHeight) }, metrics: metrics, device: device)
  }

  private static func padContent(for request: Request) -> PadRowContent {
    switch request.page {
    case .alphabetic:
      let upper = request.keyboardCase.isUppercased
      let r1Pairs = [
        ("q", "1"), ("w", "2"), ("e", "3"), ("r", "4"), ("t", "5"),
        ("y", "6"), ("u", "7"), ("i", "8"), ("o", "9"), ("p", "0"),
      ]
      let r2Pairs = [
        ("a", "@"), ("s", "#"), ("d", "$"), ("f", "&"), ("g", "*"),
        ("h", "("), ("j", ")"), ("k", "'"), ("l", "\""),
      ]
      let r3Pairs = [
        ("z", "%"), ("x", "-"), ("c", "+"), ("v", "="), ("b", "/"),
        ("n", ";"), ("m", ":"), (",", "!"), (".", "?"),
      ]
      return PadRowContent(
        row1: dualKeys(r1Pairs, upper: upper),
        row2Left: .capsLock,
        row2: dualKeys(r2Pairs, upper: upper),
        row3Edge: .shift,
        row3: dualKeys(r3Pairs, upper: upper)
      )

    case .numeric:
      return PadRowContent(
        row1: plainKeys("1234567890"),
        row2Left: .page(.symbolic),
        row2: plainKeys("@#$&*()'\""),
        row3Edge: .page(.symbolic),
        row3: plainKeys("%-+/;:!?,.")
      )

    case .symbolic, .numberPad:
      return PadRowContent(
        row1: plainKeys("1234567890"),
        row2Left: .page(.numeric),
        row2: plainKeys("€£¥_^[]{}°"),
        row3Edge: .page(.numeric),
        row3: plainKeys("§|~…\\<>!?,.")
      )
    }
  }

  private static func assemblePadRows(
    _ content: PadRowContent, request: Request, rowHeight: CGFloat
  ) -> [KeyboardRow] {
    let r1 =
      [KeyItem(action: .tab, width: .inputMultiple(1.25), isModifier: true, alignment: .bottomLeading)]
      + content.row1
      + [KeyItem(action: .backspace, width: .inputMultiple(1.25), isModifier: true, alignment: .bottomTrailing)]
    let r2 =
      [KeyItem(action: content.row2Left, width: .inputMultiple(1.55), isModifier: true, alignment: .bottomLeading)]
      + content.row2
      + [
        KeyItem(
          action: .primary(request.returnKey), width: .inputMultiple(1.95), isModifier: true, alignment: .bottomTrailing
        )
      ]
    let r3 =
      [KeyItem(action: content.row3Edge, width: .inputMultiple(2.0), isModifier: true, alignment: .bottomLeading)]
      + content.row3
      + [KeyItem(action: content.row3Edge, width: .inputMultiple(1.5), isModifier: true, alignment: .bottomTrailing)]
    return [
      KeyboardRow(items: r1, height: rowHeight),
      KeyboardRow(items: r2, height: rowHeight),
      KeyboardRow(items: r3, height: rowHeight),
      KeyboardRow(items: padBottomRow(request), height: rowHeight),
    ]
  }

  private static func padProRows(
    _ request: Request, rowHeight: CGFloat, compactHeight: CGFloat
  ) -> [KeyboardRow] {
    let upper = request.keyboardCase.isUppercased
    let shifted = request.page == .symbolic || upper
    let numberPairs = [
      ("`", "~"), ("1", "!"), ("2", "@"), ("3", "#"), ("4", "$"), ("5", "%"),
      ("6", "^"), ("7", "&"), ("8", "*"), ("9", "("), ("0", ")"), ("-", "_"), ("=", "+"),
    ]
    let numberRow =
      dualKeys(numberPairs, upper: false, swapSecondary: request.page == .symbolic)
      + [KeyItem(action: .backspace, width: .inputMultiple(1.55), isModifier: true, alignment: .bottomTrailing)]
    let r1 =
      [KeyItem(action: .tab, width: .inputMultiple(1.55), isModifier: true, alignment: .bottomLeading)]
      + plainKeys("qwertyuiop", upper: upper)
      + dualKeys([("[", "{"), ("]", "}"), ("\\", "|")], upper: false, swapSecondary: shifted)
    let r2 =
      [KeyItem(action: .capsLock, width: .inputMultiple(1.78), isModifier: true, alignment: .bottomLeading)]
      + plainKeys("asdfghjkl", upper: upper)
      + dualKeys([(";", ":"), ("'", "\"")], upper: false, swapSecondary: shifted)
      + [
        KeyItem(
          action: .primary(request.returnKey), width: .inputMultiple(1.78), isModifier: true, alignment: .bottomTrailing
        )
      ]
    let r3 =
      [KeyItem(action: .shift, width: .inputMultiple(2.26), isModifier: true, alignment: .bottomLeading)]
      + plainKeys("zxcvbnm", upper: upper)
      + dualKeys([(",", "<"), (".", ">"), ("/", "?")], upper: false, swapSecondary: shifted)
      + [KeyItem(action: .shift, width: .inputMultiple(2.26), isModifier: true, alignment: .bottomTrailing)]
    let r4 = padBottomRow(request, isPro: true)
    return [
      KeyboardRow(items: numberRow, height: compactHeight),
      KeyboardRow(items: r1, height: rowHeight),
      KeyboardRow(items: r2, height: rowHeight),
      KeyboardRow(items: r3, height: rowHeight),
      KeyboardRow(items: r4, height: rowHeight),
    ]
  }

  private static func dualKeys(
    _ pairs: [(String, String)], upper: Bool, swapSecondary: Bool = false
  ) -> [KeyItem] {
    pairs.map { primary, secondary in
      let main = swapSecondary ? secondary : (upper ? primary.uppercased() : primary)
      let alt = swapSecondary ? primary : secondary
      return KeyItem(action: .character(main), width: .input, secondary: alt)
    }
  }

  private static func plainKeys(_ string: String, upper: Bool = false) -> [KeyItem] {
    string.map { char in
      let value = upper ? String(char).uppercased() : String(char)
      return KeyItem(action: .character(value), width: .input)
    }
  }

  private static func padBottomRow(_ request: Request, isPro: Bool = false) -> [KeyItem] {
    let switchAction: KeyboardAction = request.page == .alphabetic ? .page(.numeric) : .page(.alphabetic)
    let leftUnit: CGFloat = isPro ? 0.095 : (request.isLandscape && request.isGlass ? 0.08 : 0.085)
    let rightUnit: CGFloat = isPro ? 0.145 : 0.12
    var row: [KeyItem] = []
    if request.needsGlobe {
      row.append(
        KeyItem(action: .nextKeyboard, width: .percentage(leftUnit), isModifier: true, alignment: .bottomLeading)
      )
    }
    row.append(KeyItem(action: switchAction, width: .percentage(leftUnit), isModifier: true, alignment: .bottomLeading))
    row.append(KeyItem(action: .emoji, width: .percentage(leftUnit), isModifier: true, alignment: .bottomLeading))
    row.append(KeyItem(action: .space, width: .available))
    row.append(
      KeyItem(action: switchAction, width: .percentage(rightUnit), isModifier: true, alignment: .bottomTrailing)
    )
    row.append(
      KeyItem(action: .dismissKeyboard, width: .percentage(rightUnit), isModifier: true, alignment: .bottomTrailing)
    )
    return row
  }
}
