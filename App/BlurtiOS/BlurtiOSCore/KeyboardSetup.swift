/// The two switches in iOS Settings, independent of whether the keyboard has run.
package nonisolated enum KeyboardSetup {
  case missing, needsFullAccess, ready

  /// Blurt's page in Settings may have no Keyboards row until the keyboard is added.
  package var instructions: [String] {
    let allow = "Go to Settings › Apps › Blurt › Keyboards and turn on Allow Full Access."
    switch self {
    case .missing:
      return ["Go to Settings › General › Keyboard › Keyboards. Tap Add New Keyboard and choose Blurt.", allow]

    case .needsFullAccess:
      return [allow]

    case .ready:
      return []
    }
  }

  package init(enabled: Bool, fullAccess: Bool) {
    self = enabled ? (fullAccess ? .ready : .needsFullAccess) : .missing
  }
}
