import BlurtiOSCore
import SwiftUI

/// Renders the native keyboard rows from `KeyboardLayoutSpec` at exact measured geometry.
struct BlurtKeyRows: View, Equatable {
  let layout: KeyboardLayoutSpec
  let keyboardCase: KeyboardCase
  let scheme: ColorScheme
  let engine: BlurtKeyboardEngine

  var body: some View {
    let edges = layout.metrics.edgeInsets
    GeometryReader { geometry in
      let rowWidth = max(0, geometry.size.width - edges.leading - edges.trailing)
      VStack(spacing: 0) {
        ForEach(Array(layout.rows.enumerated()), id: \.offset) { _, row in
          rowView(row, rowWidth: rowWidth)
            .frame(height: row.height)
        }
      }
      .padding(.top, edges.top)
      .padding(.leading, edges.leading)
      .padding(.bottom, edges.bottom)
      .padding(.trailing, edges.trailing)
    }
    .frame(height: layout.totalHeight)
  }

  nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.layout == rhs.layout
      && lhs.keyboardCase == rhs.keyboardCase
      && lhs.scheme == rhs.scheme
      && lhs.engine === rhs.engine
  }

  @ViewBuilder
  private func rowView(_ row: KeyboardRow, rowWidth: CGFloat) -> some View {
    if let splitIndex = row.splitIndex {
      let split = layout.splitCellWidths(for: row, in: rowWidth)
      let leftItems = Array(row.items.prefix(splitIndex))
      let rightItems = Array(row.items.dropFirst(splitIndex))
      HStack(spacing: 0) {
        ForEach(Array(leftItems.enumerated()), id: \.offset) { index, item in
          keyView(item, width: split.left[index], rowHeight: row.height, rowWidth: rowWidth)
        }
        Color.clear
          .frame(width: split.gap)
          .allowsHitTesting(false)
          .accessibilityHidden(true)
        ForEach(Array(rightItems.enumerated()), id: \.offset) { index, item in
          keyView(item, width: split.right[index], rowHeight: row.height, rowWidth: rowWidth)
        }
      }
      .coordinateSpace(name: "keyboard-row")
    } else {
      let widths = layout.cellWidths(for: row, in: rowWidth)
      let extraSideGap = row.usesSideGap ? max(0, layout.metrics.sideGap - layout.metrics.keyGap) : 0
      HStack(spacing: 0) {
        if row.isCenteredSubset {
          Spacer(minLength: 0)
        }
        ForEach(Array(row.items.enumerated()), id: \.offset) { index, item in
          if row.usesSideGap, index == 1, extraSideGap > 0 {
            Color.clear.frame(width: extraSideGap)
          }
          keyView(item, width: widths[index], rowHeight: row.height, rowWidth: rowWidth)
          if row.usesSideGap, index == row.items.count - 2, extraSideGap > 0 {
            Color.clear.frame(width: extraSideGap)
          }
        }
        if row.isCenteredSubset {
          Spacer(minLength: 0)
        }
      }
      .coordinateSpace(name: "keyboard-row")
    }
  }

  private func keyView(_ item: KeyItem, width: CGFloat, rowHeight: CGFloat, rowWidth: CGFloat) -> some View {
    KeyCapView(
      item: item,
      rowWidth: rowWidth,
      metrics: layout.metrics,
      device: layout.device,
      keyboardCase: keyboardCase,
      scheme: scheme,
      engine: engine
    )
    .frame(width: width, height: rowHeight)
  }
}
