package import CoreFoundation
package import UIKit

/// Pure layout specification for Blurt's native keyboard across iPhone, iPad, iPad Pro, and floating iPad.
package nonisolated struct KeyboardLayoutSpec: Equatable, Hashable, Sendable {
  /// Inputs for building a `KeyboardLayoutSpec`.
  package struct Request: Equatable, Hashable, Sendable {
    package let device: KeyboardDevice
    package let isLandscape: Bool
    package let page: KeyboardPage
    package let keyboardCase: KeyboardCase
    /// Whether auto-capitalization, not the user, turned Shift on. It raises
    /// letters only: the iPad Pro's symbol keys keep their unshifted legends.
    package let isAutoShifted: Bool
    package let field: UIKeyboardType
    package let returnKey: KeyboardReturnKey
    package let needsGlobe: Bool
    /// Whether `.phoneDuo` renders in split-thumb mode (ignored on other devices).
    package let isSplit: Bool
    /// Width of a hardware division region (hinge) across the keyboard, if any.
    package let divisionWidth: CGFloat

    package init(
      device: KeyboardDevice,
      isLandscape: Bool,
      page: KeyboardPage,
      keyboardCase: KeyboardCase,
      isAutoShifted: Bool = false,
      field: UIKeyboardType = .default,
      returnKey: KeyboardReturnKey = .return,
      needsGlobe: Bool = false,
      isSplit: Bool = true,
      divisionWidth: CGFloat = 0
    ) {
      self.device = device
      self.isLandscape = isLandscape
      self.page = page
      self.keyboardCase = keyboardCase
      self.isAutoShifted = isAutoShifted
      self.field = field
      self.returnKey = returnKey
      self.needsGlobe = needsGlobe
      self.isSplit = isSplit
      self.divisionWidth = divisionWidth
    }
  }

  /// Cell widths and center gap for one row of a split keyboard.
  package struct SplitRowWidths: Equatable, Sendable {
    package let left: [CGFloat]
    package let gap: CGFloat
    package let right: [CGFloat]
  }

  package let rows: [KeyboardRow]
  package let metrics: KeyboardLayoutMetrics
  package let device: KeyboardDevice

  package var totalHeight: CGFloat {
    rows.reduce(0) { $0 + $1.height } + metrics.edgeInsets.top + metrics.edgeInsets.bottom
  }

  package init(rows: [KeyboardRow], metrics: KeyboardLayoutMetrics, device: KeyboardDevice) {
    self.rows = rows
    self.metrics = metrics
    self.device = device
  }

  /// Reset a manually selected secondary page on appearance. Keep the
  /// host's dedicated phone, decimal and number pads.
  package static func openingPage(for type: UIKeyboardType) -> KeyboardPage {
    switch type {
    case .numbersAndPunctuation:
      .numeric

    case .numberPad, .decimalPad, .asciiCapableNumberPad:
      .numberPad

    default:
      .alphabetic
    }
  }

  /// Measured iPhone portrait metrics matching Apple's iOS 26+ Liquid Glass keyboard.
  package static func phonePortraitMetrics() -> KeyboardLayoutMetrics {
    let keyGap: CGFloat = 6
    let rowGap: CGFloat = 11
    let keyHeight: CGFloat = 43
    let marginSide: CGFloat = 6.5
    let marginVertical: CGFloat = 8.667
    let marginBottomKeys: CGFloat = 13
    let hostBottom: CGFloat = 10
    return KeyboardLayoutMetrics(
      rowHeight: keyHeight + rowGap,
      keyGap: keyGap,
      rowGap: rowGap,
      cornerRadius: 8,
      edgeInsets: KeyboardLayoutMetrics.EdgeInsets(
        top: marginVertical - rowGap / 2,
        leading: marginSide - keyGap / 2,
        bottom: marginBottomKeys - hostBottom - rowGap / 2,
        trailing: marginSide - keyGap / 2
      ),
      sideGap: 13.75
    )
  }

  /// Compact iPhone landscape metrics so the host text field stays visible.
  package static func phoneLandscapeMetrics() -> KeyboardLayoutMetrics {
    let keyGap: CGFloat = 5
    let rowGap: CGFloat = 7
    let keyHeight: CGFloat = 32
    let marginSide: CGFloat = 6
    return KeyboardLayoutMetrics(
      rowHeight: keyHeight + rowGap,
      keyGap: keyGap,
      rowGap: rowGap,
      cornerRadius: 7,
      edgeInsets: KeyboardLayoutMetrics.EdgeInsets(
        top: 2,
        leading: marginSide - keyGap / 2,
        bottom: 2,
        trailing: marginSide - keyGap / 2
      ),
      sideGap: 12
    )
  }

  package static func build(_ request: Request) -> Self {
    switch request.device {
    case .phone, .padFloating:
      Self.buildPhone(request)

    case .phoneDuo:
      if request.isSplit {
        Self.buildDuoSplit(request)
      } else {
        Self.buildPhone(request)
      }

    case .pad:
      Self.buildPad(request)

    case .padPro:
      Self.buildPadPro(request)
    }
  }

  /// Exact height of the keyboard container, matching `BlurtKeyboardView` so
  /// `UIInputViewController` can report a deterministic height during interactive
  /// presentations (such as pulling up on the iOS search bar).
  package func keyboardHeight(showsDigitPad: Bool, voicebarHeight: CGFloat, topMargin: CGFloat) -> CGFloat {
    if showsDigitPad {
      return 4 * metrics.rowHeight + metrics.edgeInsets.bottom + topMargin
    }
    return totalHeight + voicebarHeight + topMargin
  }

  /// Compute exact cell widths in points for a row inside `availableWidth` (after edge insets).
  /// Every cell includes half a `keyGap` on each side so touch targets tile without dead zones.
  package func cellWidths(for row: KeyboardRow, in availableWidth: CGFloat) -> [CGFloat] {
    guard
      availableWidth > 0,  // mutate-ok: at width zero every path below returns zeros as well
      !row.items.isEmpty
    else {
      return row.items.map { _ in 0 }
    }
    let unit = availableWidth / 10
    if row.usesSideGap, row.items.count >= 3 {
      let middleCount = row.items.count - 2
      let extraPerSide = max(0, metrics.sideGap - metrics.keyGap)
      if middleCount == 7 {
        let middleTotal = CGFloat(middleCount) * unit
        let sideWidth = max(0, (availableWidth - middleTotal - 2 * extraPerSide) / 2)
        return [sideWidth] + Array(repeating: unit, count: middleCount) + [sideWidth]
      }
      // Numeric / symbolic row 3 (5 wider punctuation keys between #+= and Delete).
      let sideWidth = availableWidth * 0.13
      let middleTotal = max(0, availableWidth - 2 * sideWidth - 2 * extraPerSide)
      let middleWidth = middleTotal / CGFloat(middleCount)
      return [sideWidth] + Array(repeating: middleWidth, count: middleCount) + [sideWidth]
    }
    if row.isCenteredSubset {
      return Array(repeating: unit, count: row.items.count)
    }
    return resolveFlexibleWidths(row.items, availableWidth: availableWidth, unit: unit)
  }

  /// Compute cell widths and center gap for a split keyboard row.
  package func splitCellWidths(for row: KeyboardRow, in availableWidth: CGFloat) -> SplitRowWidths {
    guard let splitIndex = row.splitIndex else {
      return SplitRowWidths(left: cellWidths(for: row, in: availableWidth), gap: 0, right: [])
    }
    // A row with no width yet still has two halves, each key zero wide: the
    // view reads a width for every key on both sides.
    let width = max(0, availableWidth)
    let leftItems = Array(row.items.prefix(splitIndex))
    let rightItems = Array(row.items.dropFirst(splitIndex))
    let minGap = min(metrics.splitGap, width)
    let gap: CGFloat =
      if metrics.maxSplitHalfWidth > 0 {
        min(width, max(minGap, width - 2 * metrics.maxSplitHalfWidth))
      } else {
        minGap
      }
    let halfWidth = max(0, (width - gap) / 2)
    let halfUnit = halfWidth / 5
    let leftWidths = resolveFlexibleWidths(leftItems, availableWidth: halfWidth, unit: halfUnit)
    let rightWidths = resolveFlexibleWidths(rightItems, availableWidth: halfWidth, unit: halfUnit)
    return SplitRowWidths(left: leftWidths, gap: gap, right: rightWidths)
  }

  private func resolveFlexibleWidths(
    _ items: [KeyItem],
    availableWidth: CGFloat,
    unit: CGFloat
  ) -> [CGFloat] {
    var fixedTotal: CGFloat = 0
    var availableCount = 0
    let prelim: [CGFloat?] = items.map { item in
      switch item.width {
      case .input:
        fixedTotal += unit
        return unit

      case .percentage(let fraction):
        let width = availableWidth * fraction
        fixedTotal += width
        return width

      case .inputMultiple(let multiple):
        let width = unit * multiple
        fixedTotal += width
        return width

      case .available:
        availableCount += 1
        return nil
      }
    }
    if availableCount > 0 {
      let remaining = max(0, availableWidth - fixedTotal)
      let share = remaining / CGFloat(availableCount)
      return prelim.map { $0 ?? share }
    }
    guard fixedTotal > 0 else {
      return Array(repeating: availableWidth / CGFloat(items.count), count: items.count)
    }
    let scale = availableWidth / fixedTotal
    return prelim.map { ($0 ?? 0) * scale }
  }
}
