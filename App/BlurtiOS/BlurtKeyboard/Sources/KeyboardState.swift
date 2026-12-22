import BlurtiOSCore
import Observation
import SwiftUI
import UIKit

/// Live observable state of the Blurt keyboard view.
@MainActor
@Observable
final class KeyboardState {
  /// Host environment snapshot passed from `KeyboardViewController`.
  struct Environment {
    let idiom: UIUserInterfaceIdiom
    let screenSize: CGSize
    let viewWidth: CGFloat?
    let appearance: UIKeyboardAppearance?
    let interfaceStyle: UIUserInterfaceStyle
    let needsInputModeSwitchKey: Bool
  }

  static var isGlass: Bool {
    if #available(iOS 26, *) {
      return true
    }
    return false
  }

  var page: KeyboardPage = .alphabetic
  var keyboardCase: KeyboardCase = .lowercased
  var fieldType: UIKeyboardType = .default
  var returnKey: KeyboardReturnKey = .return
  var colorScheme: ColorScheme = .light
  var device: KeyboardDevice = .phone
  var isLandscape = false
  var needsGlobe = false
  var isSpacebarDragging = false

  func layout() -> KeyboardLayoutSpec {
    KeyboardLayoutSpec.build(
      KeyboardLayoutSpec.Request(
        device: device,
        isLandscape: isLandscape,
        page: page,
        keyboardCase: keyboardCase,
        field: fieldType,
        returnKey: returnKey,
        needsGlobe: needsGlobe,
        isGlass: Self.isGlass
      )
    )
  }

  func updateEnvironment(_ environment: Environment) {
    let resolvedDevice = KeyboardDevice.resolve(
      idiom: environment.idiom,
      screenSize: environment.screenSize,
      viewWidth: environment.viewWidth
    )
    if device != resolvedDevice { device = resolvedDevice }
    let landscape = environment.screenSize.width > environment.screenSize.height
    if isLandscape != landscape { isLandscape = landscape }
    if needsGlobe != environment.needsInputModeSwitchKey { needsGlobe = environment.needsInputModeSwitchKey }
    let resolvedScheme: ColorScheme
    switch environment.appearance {
    case .dark:
      resolvedScheme = .dark

    case .light:
      resolvedScheme = .light

    default:
      resolvedScheme = environment.interfaceStyle == .dark ? .dark : .light
    }
    if colorScheme != resolvedScheme { colorScheme = resolvedScheme }
  }
}
