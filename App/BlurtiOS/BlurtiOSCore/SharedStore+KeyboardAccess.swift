package import BlurtEngine
package import Foundation

extension SharedStore {
  /// The keyboard's saved credential: what it holds now, and how to replace it.
  package struct KeyboardCredential {
    let current: KeyboardAccess?
    let replace: (KeyboardAccess?) -> Bool

    package init(current: KeyboardAccess?, replace: @escaping (KeyboardAccess?) -> Bool) {
      self.current = current
      self.replace = replace
    }
  }

  /// The preferences signal readiness to the keyboard. Invalidate them before changing
  /// credentials, and publish them last so a failed write cannot enable a recording.
  /// While the credential the keyboard already holds is unchanged there is
  /// nothing to invalidate: the keyboard may be loading as the app is left, and
  /// would read the gap as setup undone.
  @MainActor
  package func publishKeyboardAccess(
    defaults: UserDefaults,
    microphoneGranted: Bool,
    apiKey: APIKeyModel,
    origin: URL,
    credential: KeyboardCredential
  ) {
    guard AIConsent.isGranted(in: defaults), microphoneGranted, !apiKey.isKeyRejected,
      let key = apiKey.current, !key.isEmpty
    else {
      remove(forKey: KeyboardPreferences.key)
      _ = credential.replace(nil)
      return
    }
    let access = KeyboardAccess(key: key, origin: origin)
    if access == credential.current, read(KeyboardPreferences.self, forKey: KeyboardPreferences.key) != nil {
      publishKeyboardPreferences(defaults: defaults)
      return
    }
    remove(forKey: KeyboardPreferences.key)
    guard credential.replace(access) else {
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
