import CoreFoundation
import KeyboardKit
import Testing

@testable import BlurtiOS

@Suite("iPad typing keyboard")
struct BlurtPadLayoutTests {
  /// An 11-inch iPad's screen in portrait, and a 13-inch one's: KeyboardKit
  /// lays the larger out as the iPad Pro's keyboard, tab and dismiss keys and all.
  private static let screens = [CGSize(width: 820, height: 1_180), CGSize(width: 1_032, height: 1_376)]

  /// An iPad's context: the full keyboard, or the phone-shaped floating one,
  /// on the screen and in the orientation named.
  private static func context(
    _ type: Keyboard.KeyboardType,
    globe: Bool,
    floating: Bool = false,
    screen: CGSize = screens[0],
    orientation: Keyboard.InterfaceOrientation = .portrait
  ) -> KeyboardContext {
    let context = KeyboardContext(settings: KeyboardSettings())
    context.deviceType = .pad
    context.deviceTypeForKeyboard = floating ? .phone : .pad
    context.interfaceOrientation = orientation
    // The long side across in landscape.
    context.screenSize = orientation.isLandscape ? CGSize(width: screen.height, height: screen.width) : screen
    context.keyboardType = type
    context.needsInputModeSwitchKey = globe
    return context
  }

  @Test(
    "Full and floating keyboards keep iPad geometry and route emoji to Blurt",
    arguments: [Keyboard.KeyboardType.alphabetic, .numeric, .symbolic, .numberPad], [false, true])
  func standardLayout(type: Keyboard.KeyboardType, globe: Bool) {
    for screen in Self.screens {
      for orientation in [Keyboard.InterfaceOrientation.portrait, .landscapeLeft] {
        for floating in [false, true] {
          let context = Self.context(type, globe: globe, floating: floating, screen: screen, orientation: orientation)
          let standard = KeyboardLayout.standard(for: context)
          let layout = KeyboardLayout.blurt(for: context)
          #expect(layout.configuration == standard.configuration)
          let expected = standard.itemRows.map { row in
            row.map { item in
              item.action == .keyboardType(.emojis) ? item.replacingAction(with: .blurtEmoji) : item
            }
          }
          #expect(layout.itemRows == expected)
          #expect(!layout.itemRows.joined().contains { $0.action == .blurtMic })
        }
      }
    }
  }

  @Test("The full keyboard adapts its row height on rotation")
  func geometry() {
    let portrait = Self.context(.alphabetic, globe: true)
    let landscape = Self.context(.alphabetic, globe: true, orientation: .landscapeLeft)
    let rowHeights = [portrait, landscape].map { KeyboardLayout.blurt(for: $0).configuration.rowHeight }
    #expect(rowHeights[0] < rowHeights[1])
  }
}
