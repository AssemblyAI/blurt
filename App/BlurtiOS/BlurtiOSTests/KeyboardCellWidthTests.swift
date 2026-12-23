import BlurtiOSCore
import CoreFoundation
import Testing

/// The arithmetic behind the keys: the margins the insets leave around the
/// caps, and how a row's cells share its width.
@Suite("Keyboard cell widths")
struct KeyboardCellWidthTests {
  private static let glass = KeyboardLayoutSpec.phonePortraitMetrics(isGlass: true)

  private static func widths(_ items: [KeyItem.Width], in width: CGFloat, usesSideGap: Bool = false) -> [CGFloat] {
    let keys = items.map { KeyItem(action: .character("x"), width: $0) }
    let row = KeyboardRow(items: keys, height: glass.rowHeight, usesSideGap: usesSideGap)
    return KeyboardLayoutSpec(rows: [row], metrics: glass, device: .phone).cellWidths(for: row, in: width)
  }

  @Test("Classic and landscape insets leave Apple's margins around the caps")
  func margins() {
    #expect(Self.glass.isGlass)

    let classic = KeyboardLayoutSpec.phonePortraitMetrics(isGlass: false)
    #expect(!classic.isGlass)
    #expect(classic.edgeInsets.leading + classic.keyGap / 2 == 3)
    #expect(classic.edgeInsets.trailing + classic.keyGap / 2 == 3)
    #expect(abs(classic.edgeInsets.top + classic.rowGap / 2 - 8.667) < 0.001)
    #expect(classic.edgeInsets.bottom + classic.rowGap / 2 == 4)

    for isGlass in [true, false] {
      let landscape = KeyboardLayoutSpec.phoneLandscapeMetrics(isGlass: isGlass)
      #expect(landscape.edgeInsets.leading + landscape.keyGap / 2 == 6)
      #expect(landscape.edgeInsets.trailing + landscape.keyGap / 2 == 6)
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
}
