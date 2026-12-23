package import BlurtEngine
package import Foundation

extension SharedStore {
  /// The preferences signal readiness to the keyboard. Invalidate them before changing
  /// credentials, and publish them last so a failed write cannot enable a recording.
  @MainActor
  package func publishKeyboardAccess(
    defaults: UserDefaults,
    microphoneGranted: Bool,
    apiKey: APIKeyModel,
    origin: URL,
    replace: (KeyboardAccess?) -> Bool
  ) {
    remove(forKey: KeyboardPreferences.key)
    guard AIConsent.isGranted(in: defaults), microphoneGranted, !apiKey.isKeyRejected,
      let key = apiKey.current, !key.isEmpty
    else {
      _ = replace(nil)
      return
    }
    guard replace(KeyboardAccess(key: key, origin: origin)) else {
      return
    }
    let soundKey = SoundPackStore.defaultsKey
    unsafe self.defaults.set(defaults.string(forKey: soundKey), forKey: soundKey)
    write(KeyboardPreferences(defaults: defaults), forKey: KeyboardPreferences.key)
  }
}
