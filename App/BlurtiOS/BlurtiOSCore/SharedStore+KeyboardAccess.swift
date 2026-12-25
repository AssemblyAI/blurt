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
    self.defaults.set(defaults.string(forKey: soundKey), forKey: soundKey)
    write(KeyboardPreferences(defaults: defaults), forKey: KeyboardPreferences.key)
  }

  /// Syncs preference-only changes (styles, shortcuts, enhanced transcripts,
  /// sound pack) to an already-published keyboard without rewriting the
  /// Keychain credential.
  @MainActor
  package func publishKeyboardPreferences(defaults: UserDefaults) {
    guard let current = read(KeyboardPreferences.self, forKey: KeyboardPreferences.key) else {
      return
    }
    let soundKey = SoundPackStore.defaultsKey
    let sound = defaults.string(forKey: soundKey)
    if self.defaults.string(forKey: soundKey) != sound {
      self.defaults.set(sound, forKey: soundKey)
    }
    let updated = KeyboardPreferences(defaults: defaults)
    if updated != current {
      write(updated, forKey: KeyboardPreferences.key)
    }
  }
}
