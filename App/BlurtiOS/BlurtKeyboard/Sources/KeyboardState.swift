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
    let screenSize: CGSize?
    let viewWidth: CGFloat?
    let needsInputModeSwitchKey: Bool
    let divisionWidth: CGFloat
    let verticalSizeClass: UIUserInterfaceSizeClass

    init(
      idiom: UIUserInterfaceIdiom,
      screenSize: CGSize?,
      viewWidth: CGFloat?,
      needsInputModeSwitchKey: Bool,
      divisionWidth: CGFloat = 0,
      verticalSizeClass: UIUserInterfaceSizeClass = .unspecified
    ) {
      self.idiom = idiom
      self.screenSize = screenSize
      self.viewWidth = viewWidth
      self.needsInputModeSwitchKey = needsInputModeSwitchKey
      self.divisionWidth = divisionWidth
      self.verticalSizeClass = verticalSizeClass
    }
  }

  var page: KeyboardPage = .alphabetic
  var keyboardCase: KeyboardCase = .lowercased
  var fieldType: UIKeyboardType = .default
  var returnKey: KeyboardReturnKey = .return
  var device: KeyboardDevice = .phone
  var isLandscape = false
  var needsGlobe = false
  var isSplitEnabled = true
  var divisionWidth: CGFloat = 0
  var isSpacebarDragging = false
  var gestureResetID = 0

  @ObservationIgnored private var hasResolvedScreen = false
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
      isSplit: isSplitEnabled,
      divisionWidth: divisionWidth
    )
    if let cachedLayout, cachedLayout.request == request {
      return cachedLayout.spec
    }
    let spec = KeyboardLayoutSpec.build(request)
    cachedLayout = (request, spec)
    return spec
  }

  func syncSplitPreference(store: SharedStore) {
    let preferred = store.duoSplitKeyboard
    if isSplitEnabled != preferred { isSplitEnabled = preferred }
  }

  func toggleSplit(store: SharedStore) {
    isSplitEnabled.toggle()
    store.setDuoSplitKeyboard(isSplitEnabled)
  }

  func updateEnvironment(_ environment: Environment) {
    if let screenSize = environment.screenSize, screenSize.width > 0, screenSize.height > 0 {
      hasResolvedScreen = true
      let resolvedDevice = KeyboardDevice.resolve(
        idiom: environment.idiom,
        screenSize: screenSize,
        viewWidth: environment.viewWidth,
        hasDivisionRegion: environment.divisionWidth > 0
      )
      if device != resolvedDevice { device = resolvedDevice }
      let landscape = screenSize.width > screenSize.height
      if isLandscape != landscape { isLandscape = landscape }
    } else if !hasResolvedScreen {
      // Never infer landscape from the keyboard's own bounds (which are always wider than tall).
      let fallbackDevice: KeyboardDevice = environment.idiom == .pad ? .pad : .phone
      if device != fallbackDevice { device = fallbackDevice }
      let landscape = environment.idiom == .phone && environment.verticalSizeClass == .compact
      if isLandscape != landscape { isLandscape = landscape }
    }
    if needsGlobe != environment.needsInputModeSwitchKey { needsGlobe = environment.needsInputModeSwitchKey }
    if divisionWidth != environment.divisionWidth { divisionWidth = environment.divisionWidth }
  }
}
