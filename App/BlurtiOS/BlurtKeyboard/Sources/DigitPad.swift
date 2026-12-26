import BlurtiOSCore
import SwiftUI

/// Dedicated numeric fields have no page switch. The decimal separator
/// follows the user's region, independent of the keyboard language.
struct DigitPad: View {
  private struct Key: View {
    private static let letters = ["", "ABC", "DEF", "GHI", "JKL", "MNO", "PQRS", "TUV", "WXYZ"]

    let index: Int
    let engine: BlurtKeyboardEngine
    let scheme: ColorScheme
    let metrics: KeyboardLayoutMetrics
    @Environment(\.accessibilityReduceMotion)
    private var reduceMotion
    @State private var press: KeyPressOrder.Press?

    var body: some View {
      let pressed = press != nil
      let delete = index == 11
      let plain = delete || index == 9
      let digit = index == 9 ? Locale.current.decimalSeparator ?? "." : String(index == 10 ? 0 : index + 1)
      let action: KeyboardAction = delete ? .backspace : .character(digit)
      let inset = metrics.keyGap / 2
      VStack(spacing: 0) {
        if delete {
          Image(systemName: pressed ? "delete.left.fill" : "delete.left").font(.title2).accessibilityHidden(true)
        } else {
          Text(verbatim: digit).font(.title2)
          if index < Self.letters.count {
            Text(verbatim: Self.letters[index])
              .font(.caption2.weight(.semibold))
              .tracking(2)  // literal-ok: Apple number pad letter spacing
          }
        }
      }
      .foregroundStyle(BlurtTint.legend(scheme))
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background {
        RoundedRectangle(cornerRadius: metrics.cornerRadius, style: .continuous)
          .fill(pressed == plain ? BlurtTint.field(scheme) : Color.clear)
          .keyboardHighlight(pressed: pressed, reduceMotion: reduceMotion)
      }
      .padding(inset)
      .keyboardHitArea()
      .gesture(
        KeyTouchGesture(
          onChanged: { sample in
            if press == nil {
              press = engine.press(action)
            } else if delete, abs(sample.translation.width) > 60 || abs(sample.translation.height) > 60 {
              clearPress()
            }
          },
          onEnded: { _ in
            if let press { engine.release(press) }
            press = nil
          },
          onCancelled: clearPress
        )
      )
      .onDisappear { clearPress() }
      .onChange(of: engine.state.gestureResetID) { clearPress() }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(delete ? "Delete" : digit)
      .accessibilityIdentifier(delete ? "pad-Delete" : "pad-\(digit)")
      .accessibilityAction {
        engine.tap(action)
      }
      .accessibilityAddTraits(.isKeyboardKey)
      .accessibilityRemoveTraits(.isButton)
    }

    private func clearPress() {
      if let press { engine.cancel(press) }
      press = nil
    }
  }

  let decimal: Bool
  let needsGlobe: Bool
  let showsDismiss: Bool
  let engine: BlurtKeyboardEngine
  let scheme: ColorScheme
  let metrics: KeyboardLayoutMetrics

  var body: some View {
    VStack(spacing: 0) {
      ForEach(0..<4) { row in
        HStack(spacing: 0) {
          ForEach(0..<3) { column in
            let index = row * 3 + column
            if index == 9 {
              bottomLeadingCell
            } else {
              Key(index: index, engine: engine, scheme: scheme, metrics: metrics)
            }
          }
          if showsDismiss {
            padUtilityCell(row: row)
              .frame(maxWidth: .infinity)
          }
        }
        .frame(height: metrics.rowHeight)
      }
    }
    .padding(.horizontal, halfGap)
    .padding(.bottom, metrics.edgeInsets.bottom)
    .dynamicTypeSize(...DynamicTypeSize.large)
  }

  private var halfGap: CGFloat { metrics.keyGap / 2 }

  @ViewBuilder private var bottomLeadingCell: some View {
    if decimal, needsGlobe, !showsDismiss {
      HStack(spacing: 0) {
        globeKey
        Key(index: 9, engine: engine, scheme: scheme, metrics: metrics)
      }
    } else if decimal {
      Key(index: 9, engine: engine, scheme: scheme, metrics: metrics)
    } else if needsGlobe, !showsDismiss {
      globeKey
    } else {
      Color.clear.frame(maxWidth: .infinity)
    }
  }

  private var globeKey: some View {
    Image(systemName: "globe")
      .font(.title2)
      .foregroundStyle(BlurtTint.legend(scheme))
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .overlay { NextKeyboardOverlay(controller: engine.controller) }
      .padding(halfGap)
      .keyboardHitArea()
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("Next keyboard")
      .accessibilityAction { engine.tap(.nextKeyboard) }
      .accessibilityAddTraits(.isKeyboardKey)
      .accessibilityRemoveTraits(.isButton)
  }

  private var dismissKey: some View {
    Button {
      engine.tap(.dismissKeyboard)
    } label: {
      Image(systemName: "keyboard.chevron.compact.down")
        .font(.title2)
        .foregroundStyle(BlurtTint.legend(scheme))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .buttonStyle(.plain)
    .padding(halfGap)
    .keyboardHitArea()
    .accessibilityLabel("Hide keyboard")
    .accessibilityAddTraits(.isKeyboardKey)
    .accessibilityRemoveTraits(.isButton)
  }

  @ViewBuilder
  private func padUtilityCell(row: Int) -> some View {
    if row == 2, needsGlobe {
      globeKey
    } else if row == 3 {
      dismissKey
    } else {
      Color.clear
    }
  }
}
