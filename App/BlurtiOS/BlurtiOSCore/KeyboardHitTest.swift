package import CoreFoundation
import CoreGraphics

/// Pure geometry hit-testing for `KeyboardLayoutSpec`, matching `BlurtKeyRows`
/// so multi-touch and slide-to-key routing agree with the rendered key frames.
package nonisolated enum KeyboardHitTest {
  /// Identifies one key cell by row and column index within the active layout.
  package struct KeySlot: Hashable, Sendable {
    package let row: Int
    package let index: Int

    package init(row: Int, index: Int) {
      self.row = row
      self.index = index
    }

    package static func == (lhs: Self, rhs: Self) -> Bool {
      lhs.row == rhs.row && lhs.index == rhs.index
    }

    package func hash(into hasher: inout Hasher) {
      hasher.combine(row)
      hasher.combine(index)
    }
  }

  /// Resolved key cell under a touch point in `BlurtKeyRows` coordinates.
  package struct Target: Equatable, Sendable {
    package let slot: KeySlot
    package let item: KeyItem
    package let frame: CGRect
    package let centerX: CGFloat
    package let rowWidth: CGFloat
  }

  private struct RowContext {
    let index: Int
    let y: CGFloat
    let row: KeyboardRow
    let layout: KeyboardLayoutSpec
    let rowWidth: CGFloat
    let leadingInset: CGFloat
  }

  private struct RowSelection {
    let picked: Int
    let spans: [(start: CGFloat, width: CGFloat)]
    let itemOffset: Int
    let point: CGPoint
    let localX: CGFloat
  }

  /// Resolves the key at `point` inside a `BlurtKeyRows` container of `size`.
  ///
  /// Matches Apple's keyboard by extending edge keys across outer margins and
  /// centered-row flanks (`a` / `l`), while leaving the Duo split hinge dead.
  /// Returns `nil` when `point` is outside the keyboard beyond `edgeMargin`.
  package static func target(
    at point: CGPoint,
    in layout: KeyboardLayoutSpec,
    size: CGSize,
    edgeMargin: CGFloat = 0
  ) -> Target? {
    guard size.width > 0, size.height > 0, !layout.rows.isEmpty else {
      return nil
    }
    let edges = layout.metrics.edgeInsets
    let rowWidth = max(0, size.width - edges.leading - edges.trailing)
    guard rowWidth > 0 else {
      return nil
    }
    guard point.x >= -edgeMargin, point.x <= size.width + edgeMargin,
      point.y >= -edgeMargin, point.y <= size.height + edgeMargin
    else {
      return nil
    }
    guard let context = rowContext(atY: point.y, in: layout, rowWidth: rowWidth) else {
      return nil
    }
    let localX = point.x - context.leadingInset
    if let splitIndex = context.row.splitIndex {
      return splitTarget(point: point, localX: localX, context: context, splitIndex: splitIndex)
    }
    return fullRowTarget(point: point, localX: localX, context: context)
  }

  private static func rowContext(
    atY y: CGFloat,
    in layout: KeyboardLayoutSpec,
    rowWidth: CGFloat
  ) -> RowContext? {
    var cursorY = layout.metrics.edgeInsets.top
    let leading = layout.metrics.edgeInsets.leading
    for (index, row) in layout.rows.enumerated() {
      let nextY = cursorY + row.height
      if (index == 0 && y < cursorY) || y < nextY || index == layout.rows.count - 1 {
        return RowContext(
          index: index, y: cursorY, row: row, layout: layout, rowWidth: rowWidth, leadingInset: leading
        )
      }
      cursorY = nextY
    }
    return nil
  }

  private static func fullRowTarget(point: CGPoint, localX: CGFloat, context: RowContext) -> Target? {
    let row = context.row
    let widths = context.layout.cellWidths(for: row, in: context.rowWidth)
    guard !widths.isEmpty else {
      return nil
    }
    let extraSideGap = row.usesSideGap ? max(0, context.layout.metrics.sideGap - context.layout.metrics.keyGap) : 0
    let startX = row.isCenteredSubset ? max(0, (context.rowWidth - widths.reduce(0, +)) / 2) : 0
    var x = startX
    var spans: [(start: CGFloat, width: CGFloat)] = []
    spans.reserveCapacity(widths.count)
    for index in widths.indices {
      if row.usesSideGap, index == 1 { x += extraSideGap }
      spans.append((x, widths[index]))
      x += widths[index]
      if row.usesSideGap, index == widths.count - 2 { x += extraSideGap }
    }
    return makeTarget(point: point, localX: localX, spans: spans, itemOffset: 0, context: context)
  }

  private static func splitTarget(point: CGPoint, localX: CGFloat, context: RowContext, splitIndex: Int) -> Target? {
    let split = context.layout.splitCellWidths(for: context.row, in: context.rowWidth)
    let leftTotal = split.left.reduce(0, +)
    let rightStart = leftTotal + split.gap
    if localX > leftTotal, localX < rightStart {
      return nil
    }
    if localX <= leftTotal, !split.left.isEmpty {
      let spans = contiguousSpans(widths: split.left, startX: 0)
      return makeTarget(point: point, localX: localX, spans: spans, itemOffset: 0, context: context)
    }
    guard !split.right.isEmpty else {
      return nil
    }
    let spans = contiguousSpans(widths: split.right, startX: rightStart)
    return makeTarget(point: point, localX: localX, spans: spans, itemOffset: splitIndex, context: context)
  }

  private static func makeTarget(
    point: CGPoint,
    localX: CGFloat,
    spans: [(start: CGFloat, width: CGFloat)],
    itemOffset: Int,
    context: RowContext
  ) -> Target? {
    let picked = nearestIndex(for: localX, in: spans)
    let candidate = target(at: picked, in: spans, itemOffset: itemOffset, context: context)
    let selection = RowSelection(picked: picked, spans: spans, itemOffset: itemOffset, point: point, localX: localX)
    return refinePrimaryTarget(candidate, selection: selection, context: context)
  }

  private static func target(
    at picked: Int,
    in spans: [(start: CGFloat, width: CGFloat)],
    itemOffset: Int,
    context: RowContext
  ) -> Target {
    let span = spans[picked]
    let itemIndex = itemOffset + picked
    return Target(
      slot: KeySlot(row: context.index, index: itemIndex),
      item: context.row.items[itemIndex],
      frame: CGRect(
        x: context.leadingInset + span.start,
        y: context.y,
        width: span.width,
        height: context.row.height
      ),
      centerX: span.start + span.width / 2,
      rowWidth: context.rowWidth
    )
  }

  private static func contiguousSpans(widths: [CGFloat], startX: CGFloat) -> [(start: CGFloat, width: CGFloat)] {
    var x = startX
    var spans: [(start: CGFloat, width: CGFloat)] = []
    spans.reserveCapacity(widths.count)
    for width in widths {
      spans.append((x, width))
      x += width
    }
    return spans
  }

  private static func nearestIndex(for x: CGFloat, in spans: [(start: CGFloat, width: CGFloat)]) -> Int {
    for (index, span) in spans.enumerated() where x >= span.start && x <= span.start + span.width {
      return index
    }
    if let first = spans.first, x < first.start {
      return 0
    }
    if let last = spans.last, x > last.start + last.width {
      return spans.count - 1
    }
    // Falls inside an interior side gap (between Shift/123 and z/., or m/' and Delete):
    // resolve to whichever adjacent cell center is nearer.
    var best = 0
    var bestDistance = CGFloat.greatestFiniteMagnitude
    for (index, span) in spans.enumerated() {
      let distance = abs(x - (span.start + span.width / 2))
      if distance < bestDistance {
        bestDistance = distance
        best = index
      }
    }
    return best
  }
}

nonisolated extension KeyboardHitTest {
  /// Biases touches on the outer bezel or gaps around Return away from accidental
  /// newlines/submissions while keeping the visible Return key cap tappable.
  private static func refinePrimaryTarget(
    _ candidate: Target,
    selection: RowSelection,
    context: RowContext
  ) -> Target? {
    guard case .primary = candidate.item.action else {
      return candidate
    }
    let metrics = context.layout.metrics
    let capInsetX = metrics.keyGap / 2
    let capInsetY = metrics.rowGap / 2
    // Outer right bezel past Return's visible cap or bottom bezel below it: ignore
    // palm/edge grazes instead of snapping them onto Return.
    if selection.point.x > candidate.frame.maxX - capInsetX || selection.point.y > candidate.frame.maxY - capInsetY {
      return nil
    }
    // Upper gap above Return's visible cap: resolve to the row above (e.g. m / Delete)
    // when one exists, otherwise ignore.
    if selection.point.y < candidate.frame.minY + capInsetY {
      guard context.index > 0,
        let above = rowContext(atY: context.y - 1, in: context.layout, rowWidth: context.rowWidth)
      else {
        return nil
      }
      let abovePoint = CGPoint(x: selection.point.x, y: context.y - 1)
      if let splitIndex = above.row.splitIndex {
        return splitTarget(point: abovePoint, localX: selection.localX, context: above, splitIndex: splitIndex)
      }
      return fullRowTarget(point: abovePoint, localX: selection.localX, context: above)
    }
    // Left gap (plus a small Space-adjacent guard band): bias toward the preceding
    // key (typically Space or `.`) instead of Return.
    let leadingGuard: CGFloat =
      if selection.picked > 0, context.row.items[selection.itemOffset + selection.picked - 1].action == .space {
        capInsetX + 4
      } else {
        capInsetX
      }
    if selection.point.x < candidate.frame.minX + leadingGuard {
      guard selection.picked > 0 else {
        return nil
      }
      return target(
        at: selection.picked - 1, in: selection.spans, itemOffset: selection.itemOffset, context: context
      )
    }
    return candidate
  }
}
