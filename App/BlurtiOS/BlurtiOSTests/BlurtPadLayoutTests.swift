import BlurtiOSCore
import CoreGraphics
import Testing
import UIKit

@Suite("iPad typing keyboard")
struct BlurtPadLayoutTests {
  private static let screens = [CGSize(width: 834, height: 1_210), CGSize(width: 1_032, height: 1_376)]

  @Test("Device resolution distinguishes iPhone, iPad, iPad Pro 13\", and floating iPad")
  func deviceResolution() {
    #expect(KeyboardDevice.resolve(idiom: .phone, screenSize: CGSize(width: 402, height: 874)) == .phone)
    #expect(KeyboardDevice.resolve(idiom: .pad, screenSize: Self.screens[0], viewWidth: 834) == .pad)
    #expect(KeyboardDevice.resolve(idiom: .pad, screenSize: Self.screens[1], viewWidth: 1_032) == .padPro)
    #expect(KeyboardDevice.resolve(idiom: .pad, screenSize: Self.screens[0], viewWidth: 320) == .padFloating)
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
}
