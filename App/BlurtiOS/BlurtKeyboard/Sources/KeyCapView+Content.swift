import BlurtDesign
import BlurtiOSCore
import SwiftUI

/// The preview and its stem share a silhouette so the original key and
/// small letter are covered as soon as the enlarged letter appears.
private struct ExpandedKey: Shape {
  let metrics: KeyboardLayoutMetrics
  let capWidth: CGFloat
  let shift: CGFloat

  nonisolated func path(in rect: CGRect) -> Path {
    let left = rect.midX - shift - capWidth / 2
    let right = left + capWidth
    let radius = metrics.cornerRadius
    let neck = rect.maxY - metrics.capHeight + 3
    let shoulder = neck - 25
    let topRadius = radius + 4
    var path = Path()
    path.move(to: CGPoint(x: rect.minX, y: shoulder))
    let topLeft = CGPoint(x: rect.minX, y: rect.minY)
    let topRight = CGPoint(x: rect.maxX, y: rect.minY)
    let edge = CGPoint(x: rect.maxX, y: shoulder)
    path.addArc(tangent1End: topLeft, tangent2End: topRight, radius: topRadius)
    path.addArc(tangent1End: topRight, tangent2End: edge, radius: topRadius)
    path.addLine(to: edge)
    path.addCurve(
      to: CGPoint(x: right, y: neck),
      control1: CGPoint(x: rect.maxX, y: neck - 10),
      control2: CGPoint(x: right, y: neck - 12)
    )
    let bottomRight = CGPoint(x: right, y: rect.maxY)
    let bottomLeft = CGPoint(x: left, y: rect.maxY)
    let stem = CGPoint(x: left, y: neck)
    path.addArc(tangent1End: bottomRight, tangent2End: bottomLeft, radius: radius)
    path.addArc(tangent1End: bottomLeft, tangent2End: stem, radius: radius)
    path.addLine(to: stem)
    path.addCurve(
      to: CGPoint(x: rect.minX, y: shoulder),
      control1: CGPoint(x: left, y: neck - 12),
      control2: CGPoint(x: rect.minX, y: neck - 10)
    )
    path.closeSubpath()
    return path
  }
}

extension KeyCapView {
  private var letterFontSize: CGFloat {
    if isPad {
      return keyboardCase.isUppercased ? 21 : 22.5
    }
    if keyboardCase.isUppercased || engine.state.page != .alphabetic {
      return 22
    }
    return metrics.isGlass ? 25 : 26
  }

  private var legendOffset: CGFloat {
    if isPad {
      return keyboardCase.isUppercased ? 0 : -1
    }
    if keyboardCase.isUppercased || engine.state.page != .alphabetic {
      return metrics.isGlass ? -1 : 0
    }
    return metrics.isGlass ? -2.5 : -3.5
  }

  private var symbolFontSize: CGFloat {
    isPad || metrics.isGlass ? 19 : 20
  }

  private var labelFontSize: CGFloat {
    isPad ? 15 : (metrics.isGlass ? 18 : 16)
  }

  private var shiftSymbol: String {
    switch keyboardCase {
    case .lowercased:
      "shift"

    case .uppercased:
      "shift.fill"

    case .capsLocked:
      "capslock.fill"
    }
  }

  private var contentAlignment: Alignment {
    switch item.alignment {
    case .center:
      .center

    case .bottomLeading:
      .bottomLeading

    case .bottomTrailing:
      .bottomTrailing
    }
  }

  private var edgeContentPadding: EdgeInsets {
    switch item.alignment {
    case .center:
      EdgeInsets()

    case .bottomLeading:
      EdgeInsets(top: 0, leading: 12, bottom: 10, trailing: 0)

    case .bottomTrailing:
      EdgeInsets(top: 0, leading: 0, bottom: 10, trailing: 12)
    }
  }

  @ViewBuilder
  func capBody(pressed: Bool, flicked: Bool) -> some View {
    capLegend(pressed: pressed, flicked: flicked)
      .foregroundStyle(capForeground)
      .opacity(engine.state.isSpacebarDragging ? 0 : 1)
      .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: contentAlignment)
      .padding(edgeContentPadding)
  }

  @ViewBuilder
  private func capLegend(pressed: Bool, flicked: Bool) -> some View {
    switch item.action {
    case .character(let text):
      characterBody(text, flicked: flicked)

    case .space:
      Text(verbatim: metrics.isGlass || isPad ? " " : "space")
        .font(.system(size: labelFontSize))

    case .primary(let key):
      primaryLegend(key)

    case .page(let page):
      Text(verbatim: pageTitle(page))
        .font(.system(size: page == .symbolic ? 14 : labelFontSize))  // literal-ok: Apple's #+= legend

    case .urlDomain:
      Text(verbatim: ".com")
        .font(.system(size: labelFontSize, weight: .regular))

    default:
      if let symbol = controlSymbol(for: item.action, pressed: pressed) {
        let size = item.action == .emoji && isPad ? 21 : symbolFontSize
        Image(systemName: symbol)
          .font(.system(size: size, weight: .regular))
          .accessibilityHidden(true)
      }
    }
  }

  @ViewBuilder
  private func primaryLegend(_ key: KeyboardReturnKey) -> some View {
    if metrics.isGlass, let symbol = key.glassSymbol {
      Image(systemName: symbol)
        .font(.system(size: symbolFontSize, weight: .regular))
        .accessibilityHidden(true)
    } else {
      Text(verbatim: key.title)
        .font(.system(size: labelFontSize, weight: .regular))
    }
  }

  private func pageTitle(_ page: KeyboardPage) -> String {
    switch page {
    case .numeric:
      isPad ? ".?123" : "123"

    case .symbolic:
      "#+="

    case .alphabetic:
      "ABC"

    case .numberPad:
      "123"
    }
  }

  private func controlSymbol(for action: KeyboardAction, pressed: Bool) -> String? {
    switch action {
    case .shift:
      shiftSymbol

    case .capsLock:
      keyboardCase == .capsLocked ? "capslock.fill" : "capslock"

    case .backspace:
      pressed ? "delete.left.fill" : "delete.left"

    case .tab:
      "arrow.right.to.line"

    case .emoji:
      "face.smiling"

    case .nextKeyboard:
      "globe"

    case .dismissKeyboard:
      "keyboard.chevron.compact.down"

    case .mic:
      "mic.fill"

    default:
      nil
    }
  }

  @ViewBuilder
  private func characterBody(_ text: String, flicked: Bool) -> some View {
    if let secondary = item.secondary, isPad {
      let secondarySize: CGFloat = flicked ? 16 : 12
      let primarySize: CGFloat = keyboardCase.isUppercased ? 20 : 21.5
      VStack(spacing: 1) {
        Text(verbatim: secondary)
          .font(.system(size: secondarySize, weight: flicked ? .medium : .regular))
          .foregroundStyle(flicked ? capForeground : BlurtTint.secondaryLegend(scheme))
        Text(verbatim: text)
          .font(.system(size: primarySize, weight: .regular))
          .foregroundStyle(flicked ? BlurtTint.secondaryLegend(scheme) : capForeground)
      }
    } else if !isPad, engine.state.page == .alphabetic, item.width != .input {
      // Field-specific shortcuts beside Space use the bottom row's type.
      Text(verbatim: text).font(.system(size: labelFontSize))
    } else {
      Text(verbatim: text)
        .font(.system(size: letterFontSize, weight: .regular))
        .offset(y: legendOffset)
    }
  }

  func pressCallout(text: String, center: CGFloat, cellWidth: CGFloat) -> some View {
    // Apple expands the key itself. The outside edge stays straight on Q and P.
    let capWidth = cellWidth - metrics.keyGap
    let width = capWidth + 24
    let inset = (width + metrics.keyGap) / 2
    let shift = min(max(inset, center), rowWidth - inset) - center
    let head = metrics.rowHeight + 13
    return Text(verbatim: text)
      .font(.system(size: 37, weight: .regular))  // literal-ok: measured character preview
      .foregroundStyle(BlurtTint.legend(scheme))
      .frame(width: width, height: head)
      .frame(height: head + metrics.capHeight, alignment: .top)
      .background(
        BlurtTint.field(scheme),
        in: ExpandedKey(metrics: metrics, capWidth: capWidth, shift: shift)
      )
      .offset(x: shift, y: -metrics.rowGap / 2)  // literal-ok: align to the cap, inside the row gap
  }

  func diacriticCallout(menu: KeyboardDiacritics.Menu, selectedIndex: Int) -> some View {
    let shadowColor = Color.black.opacity(scheme == .dark ? 0.5 : 0.25)  // literal-ok: Apple diacritic callout shadow
    return HStack(spacing: 2) {  // literal-ok: Apple diacritic callout spacing
      ForEach(Array(menu.choices.enumerated()), id: \.offset) { index, char in
        let selected = index == selectedIndex
        Text(verbatim: char)
          .font(.system(size: 22, weight: .regular))  // literal-ok: Apple diacritic callout glyph size
          .foregroundStyle(selected ? Color.white : BlurtTint.legend(scheme))
          .lineLimit(1)
          .minimumScaleFactor(0.6)
          .frame(width: menu.pitch - 2, height: 40)  // literal-ok: Apple diacritic cell size
          .background(
            selected ? Color(uiColor: .systemBlue) : Color.clear,
            in: RoundedRectangle(cornerRadius: DesignTokens.Metrics.keyGap, style: .continuous)
          )
      }
    }
    .fixedSize()
    .padding(DesignTokens.Metrics.styleChipGap)
    .background(
      BlurtTint.field(scheme),
      in: RoundedRectangle(cornerRadius: metrics.cornerRadius + 2, style: .continuous)
    )
    .shadow(color: shadowColor, radius: 6, x: 0, y: 3)  // literal-ok: Apple diacritic callout shadow
    .allowsHitTesting(false)
  }
}
