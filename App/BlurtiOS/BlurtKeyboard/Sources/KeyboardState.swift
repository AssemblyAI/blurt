import BlurtiOSCore
import Observation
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
  var device: KeyboardDevice = .phone
  var isLandscape = false
  var needsGlobe = false
  var isSpacebarDragging = false

  @ObservationIgnored private var cachedLayout: (request: KeyboardLayoutSpec.Request, spec: KeyboardLayoutSpec)?

  func layout() -> KeyboardLayoutSpec {
    let request = KeyboardLayoutSpec.Request(
      device: device,
      isLandscape: isLandscape,
      page: page,
      keyboardCase: keyboardCase,
      field: fieldType,
      returnKey: returnKey,
      needsGlobe: needsGlobe,
      isGlass: Self.isGlass
    )
    if let cachedLayout, cachedLayout.request == request {
      return cachedLayout.spec
    }
    let spec = KeyboardLayoutSpec.build(request)
    cachedLayout = (request, spec)
    return spec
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
  }
}
