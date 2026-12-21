import BlurtiOSCore
import KeyboardKit
import SwiftUI

/// Dedicated numeric fields have no page switch. The decimal separator
/// follows the user's region, independent of the keyboard language.
struct DigitPad: View {
  private struct Key: View {
    private static let letters = ["", "ABC", "DEF", "GHI", "JKL", "MNO", "PQRS", "TUV", "WXYZ"]

    let index: Int
    let services: KeyboardServices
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
      .keyboardButtonGestures(
        for: action,
        actionHandler: services.actionHandler,
        repeatTimer: services.repeatGestureTimer,
        calloutContext: nil,
        isPressed: $pressed
      )
      .keyboardGestureConfiguration(GestureButtonConfiguration(repeatDelay: BackspaceRepeat.delay))
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(delete ? "Delete" : digit)
      .accessibilityIdentifier(delete ? "pad-Delete" : "pad-\(digit)")
      .accessibilityAddTraits(.isKeyboardKey)
      .accessibilityAction {
        services.actionHandler.handle(.press, on: action)
        services.actionHandler.handle(.release, on: action)
      }
    }
  }

  let decimal: Bool
  let services: KeyboardServices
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
              Key(index: index, services: services, scheme: scheme, configuration: configuration)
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
