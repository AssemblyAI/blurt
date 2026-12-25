import BlurtiOSCore
import CoreFoundation
import Testing
import UIKit

/// The arithmetic behind the keys: the margins the insets leave around the
/// caps, and how a row's cells share its width.
@Suite("Keyboard cell widths")
struct KeyboardCellWidthTests {
  private static let glass = KeyboardLayoutSpec.phonePortraitMetrics()

  private static func widths(_ items: [KeyItem.Width], in width: CGFloat, usesSideGap: Bool = false) -> [CGFloat] {
    let keys = items.map { KeyItem(action: .character("x"), width: $0) }
    let row = KeyboardRow(items: keys, height: glass.rowHeight, usesSideGap: usesSideGap)
    return KeyboardLayoutSpec(rows: [row], metrics: glass, device: .phone).cellWidths(for: row, in: width)
  }

  @Test("Landscape and split insets leave the measured margins around the caps")
  func margins() {
    let landscape = KeyboardLayoutSpec.phoneLandscapeMetrics()
    #expect(landscape.edgeInsets.leading + landscape.keyGap / 2 == 6)
    #expect(landscape.edgeInsets.trailing + landscape.keyGap / 2 == 6)
    for (isLandscape, top) in [(false, 8.667), (true, 6)] as [(Bool, CGFloat)] {
      let duo = KeyboardLayoutSpec.duoSplitMetrics(isLandscape: isLandscape)
      #expect(abs(duo.edgeInsets.top + duo.rowGap / 2 - top) < 0.001)
      #expect(duo.edgeInsets.leading + duo.keyGap / 2 == 6.5)
      #expect(duo.edgeInsets.trailing + duo.keyGap / 2 == 6.5)
    }
  }

  @Test(
    "Every phone row fills its width, less the gaps beside its side keys",
    arguments: [KeyboardPage.alphabetic, .numeric, .symbolic], [320, 395, 420.5] as [CGFloat])
  func rowsFill(page: KeyboardPage, width: CGFloat) {
    let layout = KeyboardLayoutSpec.build(
      KeyboardLayoutSpec.Request(
        device: .phone, isLandscape: false, page: page, keyboardCase: .lowercased, field: .URL
      )
    )
    let sideGaps = 2 * (layout.metrics.sideGap - layout.metrics.keyGap)
    for row in layout.rows where !row.isCenteredSubset {
      let cells = layout.cellWidths(for: row, in: width)
      let total = cells.reduce(0, +) + (row.usesSideGap ? sideGaps : 0)
      #expect(abs(total - width) < 0.001)
    }
    // Between Shift and Delete the letters keep the width of the rows above;
    // the punctuation between #+= and Delete takes what those two keys leave.
    let third = layout.cellWidths(for: layout.rows[2], in: width)
    if page == .alphabetic {
      #expect(third.dropFirst().dropLast().allSatisfy { abs($0 - width / 10) < 0.001 })
    } else {
      #expect(abs(third[0] - width * 0.13) < 0.001)
      #expect(third.first == third.last)
    }
  }

  @Test("A side-gap row keeps its gaps with a single key between the side keys")
  func narrowSideGapRow() {
    let cells = Self.widths([.percentage(0.13), .input, .percentage(0.13)], in: 100, usesSideGap: true)
    let sideGaps = 2 * (Self.glass.sideGap - Self.glass.keyGap)
    #expect(cells == [13, 100 - 26 - sideGaps, 13])
  }

  @Test("Fixed keys keep their share and the flexible ones split what is left")
  func flexibleWidths() {
    #expect(Self.widths([.input, .inputMultiple(2), .available], in: 100) == [10, 20, 70])
    #expect(Self.widths([.input, .available, .available], in: 100) == [10, 45, 45])
    // With no flexible key the fixed ones stretch to fill the row, and keys
    // with no width of their own share it evenly.
    #expect(Self.widths([.percentage(0.25), .percentage(0.25)], in: 100) == [50, 50])
    #expect(Self.widths([.percentage(0), .inputMultiple(0)], in: 100) == [50, 50])
  }

  @Test("A split row keeps its least gap between uncapped halves, and both halves before it has a width")
  func splitHalves() {
    let metrics = KeyboardLayoutMetrics(
      rowHeight: 50,
      keyGap: 6,
      rowGap: 8,
      cornerRadius: 8,
      edgeInsets: KeyboardLayoutMetrics.EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0),
      splitGap: 40
    )
    let key = KeyItem(action: .character("x"), width: .input)
    let bar = KeyItem(action: .space, width: .available)
    let row = KeyboardRow(items: [key, bar, bar, key], height: 50, splitIndex: 2)
    let layout = KeyboardLayoutSpec(rows: [row], metrics: metrics, device: .phoneDuo)
    // A letter key is a fifth of its half, as in a row of five letters.
    let split = layout.splitCellWidths(for: row, in: 440)
    #expect(split.gap == 40)
    #expect(split.left == [40, 160])
    #expect(split.right == [160, 40])
    // The view reads a width for every key on both sides, even on its first pass.
    let unsized = layout.splitCellWidths(for: row, in: 0)
    #expect(unsized.gap == 0)
    #expect(unsized.left == [0, 0])
    #expect(unsized.right == [0, 0])
  }
}
