import CoreFoundation
import UIKit

/// Pure layout specification for Blurt's native keyboard across iPhone, iPad, iPad Pro, and floating iPad.
package nonisolated struct KeyboardLayoutSpec: Equatable, Hashable, Sendable {
  /// Inputs for building a `KeyboardLayoutSpec`.
  package struct Request: Equatable, Hashable, Sendable {
    package let device: KeyboardDevice
    package let isLandscape: Bool
    package let page: KeyboardPage
    package let keyboardCase: KeyboardCase
    package let field: UIKeyboardType
    package let returnKey: KeyboardReturnKey
    package let needsGlobe: Bool
    package let isGlass: Bool

    package init(
      device: KeyboardDevice,
      isLandscape: Bool,
      page: KeyboardPage,
      keyboardCase: KeyboardCase,
      field: UIKeyboardType = .default,
      returnKey: KeyboardReturnKey = .return,
      needsGlobe: Bool = false,
      isGlass: Bool = true
    ) {
      self.device = device
      self.isLandscape = isLandscape
      self.page = page
      self.keyboardCase = keyboardCase
      self.field = field
      self.returnKey = returnKey
      self.needsGlobe = needsGlobe
      self.isGlass = isGlass
    }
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

  /// Measured iPhone portrait metrics matching Apple's keyboard on iOS 26 (glass) and iOS 18 (classic).
  package static func phonePortraitMetrics(isGlass: Bool) -> KeyboardLayoutMetrics {
    if isGlass {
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
        sideGap: 13.75,
        isGlass: true
      )
    }
    let keyGap: CGFloat = 6
    let rowGap: CGFloat = 12
    let keyHeight: CGFloat = 42
    let marginSide: CGFloat = 3
    let marginVertical: CGFloat = 8.667
    // The classic extension host supplies two points of the six-point gap.
    let marginBottomKeys: CGFloat = 4
    return KeyboardLayoutMetrics(
      rowHeight: keyHeight + rowGap,
      keyGap: keyGap,
      rowGap: rowGap,
      cornerRadius: 5,
      edgeInsets: KeyboardLayoutMetrics.EdgeInsets(
        top: marginVertical - rowGap / 2,
        leading: marginSide - keyGap / 2,
        bottom: marginBottomKeys - rowGap / 2,
        trailing: marginSide - keyGap / 2
      ),
      sideGap: 14.25,
      isGlass: false
    )
  }

  /// Compact iPhone landscape metrics so the host text field stays visible.
  package static func phoneLandscapeMetrics(isGlass: Bool) -> KeyboardLayoutMetrics {
    let keyGap: CGFloat = 5
    let rowGap: CGFloat = 7
    let keyHeight: CGFloat = 32
    let marginSide: CGFloat = 6
    return KeyboardLayoutMetrics(
      rowHeight: keyHeight + rowGap,
      keyGap: keyGap,
      rowGap: rowGap,
      cornerRadius: isGlass ? 7 : 5,
      edgeInsets: KeyboardLayoutMetrics.EdgeInsets(
        top: 2,
        leading: marginSide - keyGap / 2,
        bottom: 2,
        trailing: marginSide - keyGap / 2
      ),
      sideGap: 12,
      isGlass: isGlass
    )
  }

  package static func build(_ request: Request) -> Self {
    switch request.device {
    case .phone, .padFloating:
      Self.buildPhone(request)

    case .pad:
      Self.buildPad(request)

    case .padPro:
      Self.buildPadPro(request)
    }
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
