import BlurtDesign
import CoreFoundation
import KeyboardKit
import Testing
import UIKit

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
    context.interfaceOrientation = .portrait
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
    var expected = standard.itemRows.map { row in
      row.map { $0.action == .keyboardType(.emojis) ? KeyboardAction.blurtEmoji : $0.action }
    }
    if !globe, type == .numeric || type == .symbolic {
      expected[expected.count - 1].removeAll { $0 == .blurtEmoji }
    }
    #expect(layout.itemRows.map { $0.map(\.action) } == expected)
    if !globe, type == .alphabetic, let bottom = layout.itemRows.last {
      #expect(bottom.count == 4)
      #expect(bottom[1].action == .blurtEmoji)
      #expect(bottom[1].size.width == .percentage(0.125))
      #expect(bottom[0].size.width == bottom[1].size.width)
      #expect(bottom[2].action == .space)
      #expect(bottom[2].size.width == standard.itemRows.last?[2].size.width)
    }
    // Every cell at Apple's measured geometry (`KeyboardLayoutConfiguration.blurt`).
    let configuration = KeyboardLayoutConfiguration.blurt
    #expect(layout.configuration == configuration)
    for item in layout.itemRows.joined() {
      #expect(item.size.height == configuration.rowHeight)
      #expect(item.edgeInsets == configuration.buttonInsets)
    }
  }

  @Test("Rotation keeps the phone's keys and gives the host back its space in landscape")
  func rotation() throws {
    let context = Self.context(.alphabetic, globe: false)
    context.interfaceOrientation = .landscapeLeft
    context.screenSize = CGSize(width: 874, height: 402)
    let standard = KeyboardLayout.standard(for: context)
    let landscape = KeyboardLayout.blurt(for: context)
    #expect(landscape.configuration == standard.configuration)
    #expect(landscape.itemRows.totalHeight == standard.itemRows.totalHeight)
    let bottom = try #require(landscape.itemRows.last)
    #expect(bottom[1].action == .blurtEmoji)
    #expect(bottom[1].size.width == .percentage(0.125))

    context.interfaceOrientation = .portrait
    context.screenSize = CGSize(width: 402, height: 874)
    let portrait = KeyboardLayout.blurt(for: context)
    #expect(portrait.configuration == .blurt)
    #expect(portrait.itemRows.totalHeight > landscape.itemRows.totalHeight)
  }

  @Test("Ordinary typing starts on letters, with 123 and ABC one tap away")
  func lettersFirst() throws {
    for page in [UIKeyboardType.default, .emailAddress, .webSearch, .URL, .twitter] {
      #expect(KeyboardLayout.openingPage(for: page) == .alphabetic)
    }
    let letters = KeyboardLayout.blurt(for: Self.context(.alphabetic, globe: false))
    #expect(letters.itemRows.last?.first?.action == .keyboardType(.numeric))
    #expect(KeyboardLayout.openingPage(for: .numbersAndPunctuation) == .numeric)
    for type in [UIKeyboardType.numberPad, .asciiCapableNumberPad, .decimalPad] {
      #expect(KeyboardLayout.openingPage(for: type) == .numberPad)
    }
    let layout = KeyboardLayout.blurt(for: Self.context(.numeric, globe: false))
    let first = try #require(layout.itemRows.first)
    #expect(first.map(\.action) == "1234567890".map { KeyboardAction.character(String($0)) })
    #expect(layout.itemRows.last?.first?.action == .keyboardType(.alphabetic))
    #expect(!layout.itemRows.joined().contains { $0.action == .blurtMic })
  }

  @Test("One keyboard follows different fields and their Return keys")
  func fieldActions() throws {
    let context = Self.context(.alphabetic, globe: false)
    for (type, key) in [
      (UIKeyboardType.emailAddress, UIReturnKeyType.next), (.URL, .go), (.webSearch, .search),
      (.twitter, .send), (.default, .send), (.default, .default),
    ] {
      context.textInputType = type.keyboardTextInputType
      context.returnKeyTypeOverride = key.keyboardType
      let layout = KeyboardLayout.blurt(for: context, field: type)
      let row = try #require(layout.itemRows.last)
      let actions = row.map(\.action)
      if type == .twitter {
        #expect(actions.suffix(2) == [.character("@"), .character("#")])
      } else {
        #expect(actions.last == .primary(key.keyboardType))
      }
      if type == .emailAddress {
        #expect(actions.contains(.character("@")))
        #expect(actions.contains(.urlDomain))
      }
      if type == .webSearch {
        #expect(row.last?.size.width == .percentage(0.175))
      }
    }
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
    let buttons = layout.buttonInsets
    #expect(buttons.leading + buttons.trailing == DesignTokens.Metrics.keyGap)
    #expect(buttons.top + buttons.bottom == DesignTokens.Metrics.rowGap)
    #expect(layout.edgeInsets.leading + buttons.leading == DesignTokens.Metrics.marginSide)
    #expect(layout.edgeInsets.trailing + buttons.trailing == DesignTokens.Metrics.marginSide)
    #expect(layout.edgeInsets.top + buttons.top == DesignTokens.Metrics.marginVertical)
    let bottom = layout.edgeInsets.bottom + buttons.bottom + hostBottom
    #expect(bottom == DesignTokens.Metrics.marginBottomKeys)
    let height = band + rows + bottom
    #expect(abs(height - CGFloat(glass.cap["keyboardHeight"] ?? 0)) < 0.001)
  }
}
