import BlurtiOSCore
import Foundation
import KeyboardKit
import os

/// Read both switches on activation. A previous App Group connection misses
/// first-time grants and survives revocation.
@MainActor
struct KeyboardRegistration: KeyboardStatusInspector {
  var setup: KeyboardSetup {
    let bundleID = (Bundle.main.bundleIdentifier ?? "") + ".keyboard"
    return KeyboardSetup(enabled: isKeyboardEnabled(withBundleId: bundleID), fullAccess: isFullAccessEnabled)
  }

  #if DEBUG
    /// Only ios-device.sh requests this receipt. Echo its nonce so a previous
    /// launch can never make a missing keyboard look enabled.
    static func reportIfRequested(_ setup: KeyboardSetup) {
      guard let nonce = ProcessInfo.processInfo.environment["BLURT_CHECK_KEYBOARD"] else {
        return
      }
      let state = setup == .missing ? "missing" : "enabled"
      let url = URL.cachesDirectory.appending(path: "BlurtKeyboardCheck")
      do {
        try "\(nonce) \(state)".write(to: url, atomically: true, encoding: .utf8)
      } catch {
        Logger().error("Could not write the device check receipt.")
      }
    }
  #endif
}
