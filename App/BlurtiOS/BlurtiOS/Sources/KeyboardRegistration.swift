import BlurtiOSCore
import Foundation
import KeyboardKit

/// The App Group remembers a successful connection even if iOS subsequently
/// removes the keyboard. Recheck its registration whenever Blurt becomes active.
@MainActor
struct KeyboardRegistration: KeyboardStatusInspector {
  #if DEBUG
    /// Only ios-device.sh requests this receipt. Echo its nonce so a previous
    /// launch can never make a missing keyboard look enabled.
    static func reportIfRequested(_ setup: KeyboardSetup) {
      guard let nonce = ProcessInfo.processInfo.environment["BLURT_CHECK_KEYBOARD"] else {
        return
      }
      let state = setup == .missing ? "missing" : "enabled"
      let url = URL.cachesDirectory.appending(path: "BlurtKeyboardCheck")
      try? "\(nonce) \(state)".write(to: url, atomically: true, encoding: .utf8)
    }
  #endif

  func setup(in store: SharedStore) -> KeyboardSetup {
    let bundleID = (Bundle.main.bundleIdentifier ?? "") + ".keyboard"
    return KeyboardSetup(enabled: isKeyboardEnabled(withBundleId: bundleID), everSeen: store.keyboardEverSeen)
  }
}
