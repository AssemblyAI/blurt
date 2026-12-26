import UIKit
import XCTest

/// The contrast between a control's text and its background, as drawn.
@MainActor
enum ScreenContrast {
  private struct RGB: Hashable {
    let r: UInt8
    let g: UInt8
    let b: UInt8

    /// WCAG relative luminance.
    var luminance: Double {
      func linear(_ value: UInt8) -> Double {
        let channel = Double(value) / 255
        return channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
      }
      return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    func contrast(with other: Self) -> Double {
      let (dark, light) = (min(luminance, other.luminance), max(luminance, other.luminance))
      return (light + 0.05) / (dark + 0.05)
    }
  }

  /// WCAG AA for body text.
  static let minimum = 4.5
  /// Ignore colours rarer than this share of the control: stray edge pixels.
  private static let leastShare = 0.005

  /// The commonest colour is the background. The text is the colour furthest
  /// from it that covers a real share of the control, so antialiased edges
  /// neither raise nor lower the result.
  static func ratio(in shot: XCUIScreenshot) -> Double? {
    guard let image = shot.image.cgImage,
      let context = unsafe CGContext(
        data: nil,
        width: image.width,
        height: image.height,
        bitsPerComponent: 8,
        bytesPerRow: image.width * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
      )
    else {
      return nil
    }
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    guard let data = unsafe context.data else {
      return nil
    }
    let count = image.width * image.height
    let bytes = unsafe UnsafeRawBufferPointer(start: data, count: count * 4)
    var colours: [RGB: Int] = [:]
    for offset in stride(from: 0, to: count * 4, by: 4) {
      let colour = unsafe RGB(r: bytes[offset], g: bytes[offset + 1], b: bytes[offset + 2])
      colours[colour, default: 0] += 1
    }
    guard let background = colours.max(by: { $0.value < $1.value })?.key else {
      return nil
    }
    let least = Int(Double(count) * leastShare)
    return colours.filter { $0.value >= least }.keys.map { $0.contrast(with: background) }.max()
  }
}

extension XCUIApplication {
  /// The accessibility audit, with one kind of finding checked against the
  /// screen. iOS 27 draws navigation bar buttons on glass, and the audit
  /// reports their contrast as too low whatever their colours: black on near
  /// white (19.7:1) fails. For a button in a navigation bar, the pixels decide.
  /// Anything that measures under WCAG AA still fails, as does every finding
  /// outside a bar.
  func audit(for types: XCUIAccessibilityAuditType = .all.subtracting(.dynamicType)) throws {
    try performAccessibilityAudit(for: types) { issue in
      guard issue.auditType == .contrast, let element = issue.element, element.elementType == .button,
        self.navigationBars.allElementsBoundByIndex.contains(where: { $0.frame.contains(element.frame) }),
        let ratio = ScreenContrast.ratio(in: element.screenshot())
      else {
        return false
      }
      return ratio >= ScreenContrast.minimum
    }
  }
}
