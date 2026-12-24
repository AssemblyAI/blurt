import BlurtDesign
import BlurtiOSCore
import CoreFoundation
import Testing
import UIKit

@Suite("Keyboard container height")
struct KeyboardLayoutHeightTests {
  @Test("Standard iPhone portrait keyboard height matches toolbar + key rows + top margin")
  func phonePortraitHeight() {
    let spec = KeyboardLayoutSpec.build(
      .init(device: .phone, isLandscape: false, page: .alphabetic, keyboardCase: .lowercased, field: .webSearch)
    )
    let height = spec.keyboardHeight(
      showsDigitPad: false,
      voicebarHeight: DesignTokens.Metrics.voicebarHeight,
      topMargin: DesignTokens.Metrics.marginVertical
    )
    let expected = spec.totalHeight + DesignTokens.Metrics.voicebarHeight + DesignTokens.Metrics.marginVertical
    #expect(abs(height - expected) < 0.001)
    #expect(height > 260)
  }

  @Test("Digit pad height omits toolbar and uses four rows plus bottom and top insets")
  func digitPadHeight() {
    let spec = KeyboardLayoutSpec.build(
      .init(device: .phone, isLandscape: false, page: .numberPad, keyboardCase: .lowercased, field: .numberPad)
    )
    let height = spec.keyboardHeight(
      showsDigitPad: true,
      voicebarHeight: DesignTokens.Metrics.voicebarHeight,
      topMargin: DesignTokens.Metrics.marginVertical
    )
    let expected = 4 * spec.metrics.rowHeight + spec.metrics.edgeInsets.bottom + DesignTokens.Metrics.marginVertical
    #expect(abs(height - expected) < 0.001)
  }
}
