package import CoreFoundation
package import UIKit

/// Physical keyboard form factor.
package nonisolated enum KeyboardDevice: Equatable, Hashable, Sendable {
  case phone
  case pad
  case padPro
  case padFloating

  /// Large 12.9"/13" iPad Pro screens use the 5-row keyboard with a dedicated number row.
  package static let padProThreshold: CGFloat = 1_000
  /// Floating iPad keyboards are ~320 pt wide, well below any full-width iPad window.
  package static let floatingWidthThreshold: CGFloat = 450

  package static func resolve(
    idiom: UIUserInterfaceIdiom,
    screenSize: CGSize,
    viewWidth: CGFloat? = nil
  ) -> Self {
    guard idiom == .pad else {
      return .phone
    }
    if let viewWidth, viewWidth > 0, viewWidth < Self.floatingWidthThreshold {
      return .padFloating
    }
    let shortSide = min(screenSize.width, screenSize.height)
    let longSide = max(screenSize.width, screenSize.height)
    if shortSide >= Self.padProThreshold || longSide >= 1_360 {
      return .padPro
    }
    return .pad
  }
}
