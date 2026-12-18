import BlurtDesign
import CoreFoundation
import KeyboardKit
import Testing

@testable import BlurtiOS

/// Dictation lives entirely above the keys.
@Suite("Typing keyboard")
struct BlurtLayoutTests {
  /// A phone's context on the page named, with or without the globe in the
  /// row: a phone's whatever the simulator (`BlurtPadLayoutTests` has the iPad's).
  private static func context(_ type: Keyboard.KeyboardType, globe: Bool) -> KeyboardContext {
    let context = KeyboardContext(settings: KeyboardSettings())
    context.deviceType = .phone
    context.deviceTypeForKeyboard = .phone
    context.keyboardType = type
    context.needsInputModeSwitchKey = globe
    return context
  }

  @Test(
    "all pages preserve the standard actions with and without an in-row globe",
    arguments: [Keyboard.KeyboardType.alphabetic, .numeric, .symbolic, .numberPad], [false, true])
  func standardKeys(type: Keyboard.KeyboardType, globe: Bool) {
    let context = Self.context(type, globe: globe)
    let standard = KeyboardLayout.standard(for: context)
    let layout = KeyboardLayout.blurt(for: context)
    #expect(layout.itemRows.map { $0.map(\.action) } == standard.itemRows.map { $0.map(\.action) })
    if !globe, type != .numberPad, let bottom = layout.itemRows.last {
      #expect(bottom.first?.size.width == bottom.last?.size.width)
    }
    // Every cell at Apple's measured geometry (`KeyboardLayoutConfiguration.blurt`).
    let configuration = KeyboardLayoutConfiguration.blurt
    #expect(layout.configuration == configuration)
    for item in layout.itemRows.joined() {
      #expect(item.size.height == configuration.rowHeight)
      #expect(item.edgeInsets == configuration.buttonInsets)
    }
  }

  @Test("Ordinary typing starts on letters, with 123 and ABC one tap away")
  func lettersFirst() throws {
    for page in [Keyboard.KeyboardType.alphabetic, .numeric, .symbolic] {
      #expect(KeyboardLayout.openingPage(for: page) == .alphabetic)
    }
    let letters = KeyboardLayout.blurt(for: Self.context(.alphabetic, globe: false))
    #expect(letters.itemRows.last?.first?.action == .keyboardType(.numeric))
    #expect(KeyboardLayout.openingPage(for: .numberPad) == .numberPad)
    let layout = KeyboardLayout.blurt(for: Self.context(.numeric, globe: false))
    let first = try #require(layout.itemRows.first)
    #expect(first.map(\.action) == "1234567890".map { KeyboardAction.character(String($0)) })
    #expect(layout.itemRows.last?.first?.action == .keyboardType(.alphabetic))
    #expect(!layout.itemRows.joined().contains { $0.action == .blurtMic })
  }

  @Test("the bar and the margins make Apple's band above the keys and Apple's keyboard height")
  func bands() throws {
    let glass = try AppleGeometry.load("apple-geometry-glass-402")
    let band = DesignTokens.Metrics.voicebarHeight + DesignTokens.Metrics.marginVertical
    #expect(abs(band - CGFloat(glass.cap["topBand"] ?? 0)) < 0.001)
    let rows = 4 * DesignTokens.Metrics.keyHeight + 3 * DesignTokens.Metrics.rowGap
    let layout = KeyboardLayoutConfiguration.blurt
    let hostBottom: CGFloat
    if #available(iOS 26, *) {
      hostBottom = DesignTokens.Metrics.marginGlassHost
    } else {
      hostBottom = 0
    }
    let bottom = layout.edgeInsets.bottom + layout.buttonInsets.bottom + hostBottom
    #expect(bottom == DesignTokens.Metrics.marginBottomKeys)
    let height = band + rows + bottom
    #expect(abs(height - CGFloat(glass.cap["keyboardHeight"] ?? 0)) < 0.001)
  }
}
