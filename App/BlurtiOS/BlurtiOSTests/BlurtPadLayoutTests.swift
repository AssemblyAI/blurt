import BlurtiOSCore
import CoreGraphics
import Testing
import UIKit

@Suite("iPad typing keyboard")
struct BlurtPadLayoutTests {
  private static let screens = [CGSize(width: 834, height: 1_210), CGSize(width: 1_032, height: 1_376)]

  private static func build(
    _ device: KeyboardDevice,
    page: KeyboardPage = .alphabetic,
    keyboardCase: KeyboardCase = .lowercased,
    isLandscape: Bool = false
  ) -> KeyboardLayoutSpec {
    KeyboardLayoutSpec.build(
      KeyboardLayoutSpec.Request(
        device: device, isLandscape: isLandscape, page: page, keyboardCase: keyboardCase
      )
    )
  }

  /// The margin between the screen's edge and the first cap.
  private static func sideMargin(_ device: KeyboardDevice, isLandscape: Bool) -> CGFloat {
    let metrics = build(device, isLandscape: isLandscape).metrics
    #expect(metrics.edgeInsets.leading == metrics.edgeInsets.trailing)
    return metrics.edgeInsets.leading + metrics.keyGap / 2
  }

  @Test("Device resolution distinguishes iPhone, iPad, iPad Pro 13\", and floating iPad")
  func deviceResolution() {
    #expect(KeyboardDevice.resolve(idiom: .phone, screenSize: CGSize(width: 402, height: 874)) == .phone)
    #expect(KeyboardDevice.resolve(idiom: .pad, screenSize: Self.screens[0], viewWidth: 834) == .pad)
    #expect(KeyboardDevice.resolve(idiom: .pad, screenSize: Self.screens[1], viewWidth: 1_032) == .padPro)
    #expect(KeyboardDevice.resolve(idiom: .pad, screenSize: Self.screens[0], viewWidth: 320) == .padFloating)
    // The floating keyboard is narrower than 450 pt; a view not yet laid out says nothing.
    #expect(KeyboardDevice.resolve(idiom: .pad, screenSize: Self.screens[0], viewWidth: 449) == .padFloating)
    #expect(KeyboardDevice.resolve(idiom: .pad, screenSize: Self.screens[0], viewWidth: 450) == .pad)
    #expect(KeyboardDevice.resolve(idiom: .pad, screenSize: Self.screens[0], viewWidth: 0) == .pad)
    // Either side reaching its threshold makes a Pro, in either orientation.
    #expect(KeyboardDevice.resolve(idiom: .pad, screenSize: CGSize(width: 1_000, height: 1_200)) == .padPro)
    #expect(KeyboardDevice.resolve(idiom: .pad, screenSize: CGSize(width: 1_360, height: 900)) == .padPro)
    #expect(KeyboardDevice.resolve(idiom: .pad, screenSize: CGSize(width: 999, height: 1_359)) == .pad)
  }

  @Test(
    "Full and floating keyboards build valid iPad geometry and route emoji to Blurt",
    arguments: [KeyboardPage.alphabetic, .numeric, .symbolic, .numberPad], [false, true])
  func standardLayout(page: KeyboardPage, globe: Bool) {
    for device in [KeyboardDevice.pad, .padPro, .padFloating] {
      for landscape in [false, true] {
        let layout = KeyboardLayoutSpec.build(
          KeyboardLayoutSpec.Request(
            device: device, isLandscape: landscape, page: page, keyboardCase: .lowercased, needsGlobe: globe
          )
        )
        let expectedRows = (device == .padPro && page != .numberPad) ? 5 : 4
        #expect(layout.rows.count == expectedRows)
        if page != .numberPad {
          let allItems = layout.rows.flatMap(\.items)
          #expect(!allItems.contains { $0.action == .mic })
          if device != .padFloating {
            #expect(allItems.contains { $0.action == .dismissKeyboard })
            #expect(allItems.contains { $0.action == .tab })
          }
          if globe {
            #expect(allItems.contains { $0.action == .nextKeyboard })
          }
          let width: CGFloat = device == .padFloating ? 320 : 834
          for row in layout.rows {
            let widths = layout.cellWidths(for: row, in: width)
            #expect(widths.count == row.items.count)
            #expect(widths.allSatisfy { $0 > 0 })
          }
        }
      }
    }
  }

  @Test("The full iPad keyboard adapts its row height on rotation")
  func geometry() {
    let portrait = KeyboardLayoutSpec.build(
      KeyboardLayoutSpec.Request(device: .pad, isLandscape: false, page: .alphabetic, keyboardCase: .lowercased)
    )
    let landscape = KeyboardLayoutSpec.build(
      KeyboardLayoutSpec.Request(device: .pad, isLandscape: true, page: .alphabetic, keyboardCase: .lowercased)
    )
    #expect(portrait.metrics.rowHeight == 64.5)
    #expect(landscape.metrics.rowHeight == 85.75)
    #expect(portrait.metrics.capHeight == 55.5)
    #expect(landscape.metrics.capHeight == 73.75)
    #expect(landscape.rows.last?.items.first?.action == .page(.numeric))
  }

  @Test("iPad 11-inch alphabetic keys carry dual-legend secondary characters")
  func dualLegends() {
    let pad = KeyboardLayoutSpec.build(
      KeyboardLayoutSpec.Request(device: .pad, isLandscape: false, page: .alphabetic, keyboardCase: .lowercased)
    )
    let q = pad.rows[0].items.first { $0.action == .character("q") }
    #expect(q?.secondary == "1")
    let comma = pad.rows[2].items.first { $0.action == .character(",") }
    #expect(comma?.secondary == "!")
  }

  @Test("iPad insets leave the measured side margins around the caps")
  func margins() {
    #expect(Self.sideMargin(.pad, isLandscape: false) == 9)
    #expect(Self.sideMargin(.pad, isLandscape: true) == 15)
    #expect(Self.sideMargin(.padPro, isLandscape: false) == 5)
    #expect(Self.sideMargin(.padPro, isLandscape: true) == 8)
  }

  @Test("iPad Pro symbol keys trade legends under Shift, and its number row on the symbol page")
  func proShift() {
    func legend(_ key: String, page: KeyboardPage, keyboardCase: KeyboardCase) -> String? {
      let keys = Self.build(.padPro, page: page, keyboardCase: keyboardCase).rows.flatMap(\.items)
      return keys.first { $0.action == .character(key) }?.secondary
    }
    #expect(legend("[", page: .alphabetic, keyboardCase: .lowercased) == "{")
    #expect(legend("1", page: .alphabetic, keyboardCase: .lowercased) == "!")
    #expect(legend("{", page: .alphabetic, keyboardCase: .uppercased) == "[")
    #expect(legend("[", page: .alphabetic, keyboardCase: .capsLocked) == "{")
    #expect(legend(",", page: .alphabetic, keyboardCase: .capsLocked) == "<")
    #expect(legend(".", page: .alphabetic, keyboardCase: .capsLocked) == ">")
    #expect(legend("1", page: .alphabetic, keyboardCase: .uppercased) == "!")
    #expect(legend("{", page: .symbolic, keyboardCase: .lowercased) == "[")
    #expect(legend("!", page: .symbolic, keyboardCase: .lowercased) == "1")
    #expect(legend("{", page: .numeric, keyboardCase: .lowercased) == "[")
    #expect(legend("!", page: .numeric, keyboardCase: .lowercased) == "1")
  }

  @Test("Auto-capitalization raises the iPad Pro's letters but not its symbol keys")
  func proAutoShift() {
    let request = KeyboardLayoutSpec.Request(
      device: .padPro, isLandscape: false, page: .alphabetic, keyboardCase: .uppercased, isAutoShifted: true
    )
    let actions = Set(KeyboardLayoutSpec.build(request).rows.flatMap(\.items).map(\.action))
    for key in ["Q", "/", "'", ",", ".", ";", "["] { #expect(actions.contains(.character(key))) }
    #expect(!actions.contains(.character("?")))
  }

  @Test("The iPad bottom row narrows its left keys in landscape and widens on the Pro")
  func bottomRow() {
    func widths(_ device: KeyboardDevice, isLandscape: Bool) -> [KeyItem.Width] {
      Self.build(device, isLandscape: isLandscape).rows.last?.items.map(\.width) ?? []
    }
    func row(left: CGFloat, right: CGFloat) -> [KeyItem.Width] {
      [.percentage(left), .percentage(left), .available, .percentage(right), .percentage(right)]
    }
    #expect(widths(.pad, isLandscape: false) == row(left: 0.085, right: 0.12))
    #expect(widths(.pad, isLandscape: true) == row(left: 0.08, right: 0.12))
    #expect(widths(.padPro, isLandscape: false) == row(left: 0.095, right: 0.145))
  }

  @Test(
    "Every key that types no text is drawn as a modifier, on every keyboard",
    arguments: [KeyboardDevice.phone, .phoneDuo, .pad, .padPro], [KeyboardPage.alphabetic, .numeric, .symbolic])
  func modifiers(device: KeyboardDevice, page: KeyboardPage) {
    let fields: [UIKeyboardType] = [.default, .emailAddress, .URL, .webSearch, .twitter, .numbersAndPunctuation]
    for field in fields {
      for globe in [false, true] {
        let layout = KeyboardLayoutSpec.build(
          KeyboardLayoutSpec.Request(
            device: device, isLandscape: false, page: page, keyboardCase: .lowercased, field: field, needsGlobe: globe
          )
        )
        for item in layout.rows.flatMap(\.items) {
          let typesText =
            switch item.action {
            case .character, .space, .urlDomain:
              true

            default:
              false
            }
          #expect(item.isModifier != typesText, "\(item.accessibilityLabel) on \(device) \(page)")
        }
      }
    }
  }
}
