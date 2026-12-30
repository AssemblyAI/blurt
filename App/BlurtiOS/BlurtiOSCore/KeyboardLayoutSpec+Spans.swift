package import CoreFoundation

nonisolated extension KeyboardLayoutSpec {
  /// Horizontal bounds of one key cell in row-local coordinates.
  package struct CellSpan: Equatable, Sendable {
    package let start: CGFloat
    package let width: CGFloat

    package var centerX: CGFloat { start + width / 2 }
  }

  /// Horizontal cell spans and center gap for one split keyboard row.
  package struct SplitRowSpans: Equatable, Sendable {
    package let left: [CellSpan]
    package let gap: CGFloat
    package let right: [CellSpan]

    package var leftTotal: CGFloat { left.last.map { $0.start + $0.width } ?? 0 }
    package var rightStart: CGFloat { leftTotal + gap }
  }

  private static func contiguousSpans(widths: [CGFloat], startX: CGFloat) -> [CellSpan] {
    var x = startX
    var spans: [CellSpan] = []
    spans.reserveCapacity(widths.count)
    for width in widths {
      spans.append(CellSpan(start: x, width: width))
      x += width
    }
    return spans
  }

  /// Extra horizontal gap inserted beside the outer keys when `row.usesSideGap` is set.
  package func extraSideGap(for row: KeyboardRow) -> CGFloat {
    row.usesSideGap ? max(0, metrics.sideGap - metrics.keyGap) : 0
  }

  /// Row-local horizontal cell spans for a non-split row inside `availableWidth`.
  package func cellSpans(for row: KeyboardRow, in availableWidth: CGFloat) -> [CellSpan] {
    let widths = cellWidths(for: row, in: availableWidth)
    let extra = extraSideGap(for: row)
    let startX = row.isCenteredSubset ? max(0, (availableWidth - widths.reduce(0, +)) / 2) : 0
    var x = startX
    var spans: [CellSpan] = []
    spans.reserveCapacity(widths.count)
    for index in widths.indices {
      if row.usesSideGap, index == 1 { x += extra }
      spans.append(CellSpan(start: x, width: widths[index]))
      x += widths[index]
      if row.usesSideGap, index == widths.count - 2 { x += extra }
    }
    return spans
  }

  /// Row-local horizontal cell spans and gap for a split keyboard row inside `availableWidth`.
  package func splitCellSpans(for row: KeyboardRow, in availableWidth: CGFloat) -> SplitRowSpans {
    let split = splitCellWidths(for: row, in: availableWidth)
    let left = Self.contiguousSpans(widths: split.left, startX: 0)
    let rightStart = split.left.reduce(0, +) + split.gap
    let right = Self.contiguousSpans(widths: split.right, startX: rightStart)
    return SplitRowSpans(left: left, gap: split.gap, right: right)
  }
}
