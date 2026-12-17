/// A past handshake only counts while the extension is still enabled.
package nonisolated enum KeyboardSetup {
  case missing, awaitingFirstUse, ready

  package init(enabled: Bool, everSeen: Bool) {
    self = enabled ? (everSeen ? .ready : .awaitingFirstUse) : .missing
  }
}
