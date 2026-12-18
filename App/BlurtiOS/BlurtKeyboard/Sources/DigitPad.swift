import KeyboardKit
import SwiftUI

/// Dedicated numeric fields have no page switch. The decimal separator
/// follows the user's region, independent of the keyboard language.
struct DigitPad: View {
  private struct Key: View {
    private static let letters = ["", "ABC", "DEF", "GHI", "JKL", "MNO", "PQRS", "TUV", "WXYZ"]

    let index: Int
    let handler: any KeyboardActionHandler
    let scheme: ColorScheme
    let configuration: KeyboardLayoutConfiguration
    @State private var pressed = false

    var body: some View {
      let delete = index == 11
      let plain = delete || index == 9
      let digit = index == 9 ? Locale.current.decimalSeparator ?? "." : String(index == 10 ? 0 : index + 1)
      let action = delete ? KeyboardAction.backspace : .character(digit)
      VStack(spacing: 0) {
        if delete {
          Image(systemName: "delete.left").font(.title2).accessibilityHidden(true)
        } else {
          Text(verbatim: digit).font(.title2)
          if index < Self.letters.count {
            Text(verbatim: Self.letters[index]).font(.caption2.bold())
          }
        }
      }
      .foregroundStyle(BlurtTint.legend(scheme))
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(
        pressed == plain ? BlurtTint.field(scheme) : Color.clear,
        in: RoundedRectangle(cornerRadius: configuration.buttonCornerRadius)
      )
      .padding(configuration.buttonInsets.leading)
      .keyboardHitArea()
      .keyboardButtonGestures(for: action, actionHandler: handler, calloutContext: nil, isPressed: $pressed)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(delete ? "Delete" : digit)
      .accessibilityIdentifier(delete ? "pad-Delete" : "pad-\(digit)")
      .accessibilityAddTraits(.isKeyboardKey)
      .accessibilityAction {
        handler.handle(.press, on: action)
        handler.handle(.release, on: action)
      }
    }
  }

  let decimal: Bool
  let handler: any KeyboardActionHandler
  let scheme: ColorScheme
  let configuration: KeyboardLayoutConfiguration

  var body: some View {
    VStack(spacing: 0) {
      ForEach(0..<4) { row in
        HStack(spacing: 0) {
          ForEach(0..<3) { column in
            let index = row * 3 + column
            if index == 9, !decimal {
              Color.clear.frame(maxWidth: .infinity)
            } else {
              Key(index: index, handler: handler, scheme: scheme, configuration: configuration)
            }
          }
        }
        .frame(height: configuration.rowHeight)
      }
    }
    .padding(.horizontal, configuration.buttonInsets.leading)
    .padding(.bottom, configuration.edgeInsets.bottom)
    .dynamicTypeSize(...DynamicTypeSize.large)
  }
}
