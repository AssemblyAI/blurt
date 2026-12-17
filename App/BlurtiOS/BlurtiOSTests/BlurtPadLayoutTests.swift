import CoreFoundation
import KeyboardKit
import Testing

@testable import BlurtiOS

/// Blurt's layout on an iPad: KeyboardKit's iPad keyboard, its geometry and
/// its widths untouched, with the mic added beside space
/// (`KeyboardLayout.blurt`, `KeyboardLayoutConfiguration.blurt(for:)`).
@Suite("On an iPad, Blurt's layout is KeyboardKit's with the mic in it")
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

  /// KeyboardKit's own row with the mic added beside space, and every item's
  /// size the same as KeyboardKit's: nothing resized, nothing else moved.
  private static func expectMicBesideSpace(_ context: KeyboardContext, before: Bool) throws {
    let standard = KeyboardLayout.standard(for: context)
    let layout = KeyboardLayout.blurt(for: context)
    #expect(layout.configuration == .standard(for: context))
    #expect(layout.itemRows.dropLast().map { $0.map(\.size) } == standard.itemRows.dropLast().map { $0.map(\.size) })
    let bottom = try #require(layout.itemRows.last)
    var apple = try #require(standard.itemRows.last)
    let space = try #require(apple.firstIndex { $0.action == .space })
    let mic = try #require(bottom.first { $0.action == .blurtMic })
    apple.insert(mic, at: before ? space : space + 1)
    #expect(bottom.map(\.action) == apple.map(\.action))
    #expect(bottom.map(\.size) == apple.map(\.size))
    // The mic at the size of the key leading the row (123 or ABC).
    #expect(mic.size == bottom.first?.size)
  }

  @Test(
    "the full keyboard: the mic left of space, where Apple's iPad keyboard has its own",
    arguments: [Keyboard.KeyboardType.alphabetic, .numeric, .symbolic], [false, true])
  func fullKeyboard(type: Keyboard.KeyboardType, globe: Bool) throws {
    for screen in Self.screens {
      for orientation in [Keyboard.InterfaceOrientation.portrait, .landscapeLeft] {
        let context = Self.context(type, globe: globe, screen: screen, orientation: orientation)
        try Self.expectMicBesideSpace(context, before: true)
      }
    }
  }

  @Test(
    "the floating keyboard: phone-shaped, so the mic right of space, at KeyboardKit's sizes",
    arguments: [Keyboard.KeyboardType.alphabetic, .numeric, .symbolic])
  func floatingKeyboard(type: Keyboard.KeyboardType) throws {
    try Self.expectMicBesideSpace(Self.context(type, globe: true, floating: true), before: false)
  }

  @Test("an iPad's geometry follows the orientation; a phone's is the measured one")
  func geometry() {
    let portrait = Self.context(.alphabetic, globe: true)
    let landscape = Self.context(.alphabetic, globe: true, orientation: .landscapeLeft)
    #expect(KeyboardLayoutConfiguration.blurt(for: portrait) == .standard(for: portrait))
    #expect(KeyboardLayoutConfiguration.blurt(for: landscape) == .standard(for: landscape))
    #expect(KeyboardLayoutConfiguration.blurt(for: portrait).rowHeight
      < KeyboardLayoutConfiguration.blurt(for: landscape).rowHeight)
    let phone = KeyboardContext(settings: KeyboardSettings())
    phone.deviceType = .phone
    #expect(KeyboardLayoutConfiguration.blurt(for: phone) == .blurt)
  }

  @Test("with the mic in the bar, an iPad's rows are KeyboardKit's own")
  func micInBar() {
    let context = Self.context(.alphabetic, globe: true)
    let layout = KeyboardLayout.blurt(for: context, micInRow: false)
    #expect(!layout.itemRows.joined().contains { $0.action == .blurtMic })
    #expect(
      layout.itemRows.map { $0.map(\.action) }
        == KeyboardLayout.standard(for: context).itemRows.map { $0.map(\.action) })
  }
}
