/// The two switches in iOS Settings, independent of whether the keyboard has run.
package nonisolated enum KeyboardSetup {
  case missing, needsFullAccess, ready

  package init(enabled: Bool, fullAccess: Bool) {
    self = enabled ? (fullAccess ? .ready : .needsFullAccess) : .missing
  }
}
