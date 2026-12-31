import BlurtiOSCore
import SwiftUI

/// Renders the native keyboard rows from `KeyboardLayoutSpec` at exact measured geometry.
struct BlurtKeyRows: View, Equatable {
  private struct CellPlacement {
    let slot: KeyboardHitTest.KeySlot
    let width: CGFloat
    let centerX: CGFloat
    let rowHeight: CGFloat
    let rowWidth: CGFloat
  }

  let layout: KeyboardLayoutSpec
  let keyboardCase: KeyboardCase
  let scheme: ColorScheme
  let engine: BlurtKeyboardEngine

  var body: some View {
    let edges = layout.metrics.edgeInsets
    GeometryReader { geometry in
      let rowWidth = max(0, geometry.size.width - edges.leading - edges.trailing)
      VStack(spacing: 0) {
        ForEach(Array(layout.rows.enumerated()), id: \.offset) { rowIndex, row in
          rowView(row, rowIndex: rowIndex, rowWidth: rowWidth)
            .frame(height: row.height)
        }
      }
      .padding(.top, edges.top)
      .padding(.leading, edges.leading)
      .padding(.bottom, edges.bottom)
      .padding(.trailing, edges.trailing)
      .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
      .overlay {
        KeyboardTouchOverlay(layout: layout) { engine.touches.handle($0) }
      }
    }
    .frame(height: layout.totalHeight)
    .onDisappear { engine.touches.reset() }
    .onChange(of: engine.state.gestureResetID) { engine.touches.reset() }
  }

  nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.layout == rhs.layout
      && lhs.keyboardCase == rhs.keyboardCase
      && lhs.scheme == rhs.scheme
      && lhs.engine === rhs.engine
  }

  @ViewBuilder
  private func rowView(_ row: KeyboardRow, rowIndex: Int, rowWidth: CGFloat) -> some View {
    if let splitIndex = row.splitIndex {
      splitRowView(row, rowIndex: rowIndex, splitIndex: splitIndex, rowWidth: rowWidth)
    } else {
      fullRowView(row, rowIndex: rowIndex, rowWidth: rowWidth)
    }
  }

  private func splitRowView(_ row: KeyboardRow, rowIndex: Int, splitIndex: Int, rowWidth: CGFloat) -> some View {
    let split = layout.splitCellSpans(for: row, in: rowWidth)
    let leftItems = Array(row.items.prefix(splitIndex))
    let rightItems = Array(row.items.dropFirst(splitIndex))
    return HStack(spacing: 0) {
      ForEach(Array(leftItems.enumerated()), id: \.offset) { index, item in
        keyView(
          item,
          placement: CellPlacement(
            slot: KeyboardHitTest.KeySlot(row: rowIndex, index: index),
            width: split.left[index].width,
            centerX: split.left[index].centerX,
            rowHeight: row.height,
            rowWidth: rowWidth
          )
        )
      }
      Color.clear
        .frame(width: split.gap)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
      ForEach(Array(rightItems.enumerated()), id: \.offset) { index, item in
        keyView(
          item,
          placement: CellPlacement(
            slot: KeyboardHitTest.KeySlot(row: rowIndex, index: splitIndex + index),
            width: split.right[index].width,
            centerX: split.right[index].centerX,
            rowHeight: row.height,
            rowWidth: rowWidth
          )
        )
      }
    }
  }

  private func fullRowView(_ row: KeyboardRow, rowIndex: Int, rowWidth: CGFloat) -> some View {
    let spans = layout.cellSpans(for: row, in: rowWidth)
    let extraSideGap = layout.extraSideGap(for: row)
    return HStack(spacing: 0) {
      if row.isCenteredSubset {
        Spacer(minLength: 0)
      }
      ForEach(Array(row.items.enumerated()), id: \.offset) { index, item in
        if row.usesSideGap, index == 1, extraSideGap > 0 {
          Color.clear.frame(width: extraSideGap)
        }
        keyView(
          item,
          placement: CellPlacement(
            slot: KeyboardHitTest.KeySlot(row: rowIndex, index: index),
            width: spans[index].width,
            centerX: spans[index].centerX,
            rowHeight: row.height,
            rowWidth: rowWidth
          )
        )
        if row.usesSideGap, index == row.items.count - 2, extraSideGap > 0 {
          Color.clear.frame(width: extraSideGap)
        }
      }
      if row.isCenteredSubset {
        Spacer(minLength: 0)
      }
    }
  }

  private func keyView(_ item: KeyItem, placement: CellPlacement) -> some View {
    KeyCapView(
      item: item,
      slot: placement.slot,
      touchState: engine.touches.touchState,
      cellWidth: placement.width,
      cellHeight: placement.rowHeight,
      centerX: placement.centerX,
      rowWidth: placement.rowWidth,
      metrics: layout.metrics,
      device: layout.device,
      keyboardCase: keyboardCase,
      scheme: scheme,
      engine: engine
    )
    .frame(width: placement.width, height: placement.rowHeight)
  }
}
