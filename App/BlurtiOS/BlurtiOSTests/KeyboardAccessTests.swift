import BlurtEngine
import Foundation
import Testing

@testable import BlurtiOSCore

@MainActor
@Suite("Keyboard credential publication")
struct KeyboardAccessTests {
  enum Blocker: CaseIterable { case consent, microphone, missing, rejected }

  let store = SharedStore.scratch()
  let defaults = freshDefaults()
  let apiKey = APIKeyModel(keyStore: InMemoryAPIKeyStore()) { _ in .valid }
  let origin = URL(string: "https://dictation.example.com") ?? URL(filePath: "/")

  private var ready: Bool {
    store.read(KeyboardPreferences.self, forKey: KeyboardPreferences.key) != nil
  }

  @Test("readiness is cleared before every write and restored only after success")
  func replacement() {
    AIConsent.grant(in: defaults)
    defaults.set("chime", forKey: SoundPackStore.defaultsKey)
    for succeeds in [true, false] {
      apiKey.save("current")
      var written: KeyboardAccess?
      store.publishKeyboardAccess(
        defaults: defaults,
        microphoneGranted: true,
        apiKey: apiKey,
        origin: origin,
        credential: .init(current: nil) { access in
          #expect(!ready)
          written = access
          return succeeds
        }
      )
      #expect(written == KeyboardAccess(key: "current", origin: origin))
      #expect(ready == succeeds)
    }
    #expect(store.defaults.string(forKey: SoundPackStore.defaultsKey) == "chime")
  }

  @Test("an unchanged credential keeps readiness up and only syncs the preferences")
  func unchanged() {
    AIConsent.grant(in: defaults)
    apiKey.save("current")
    let access = KeyboardAccess(key: "current", origin: origin)
    var writes = 0
    func publish(current: KeyboardAccess?) {
      store.publishKeyboardAccess(
        defaults: defaults,
        microphoneGranted: true,
        apiKey: apiKey,
        origin: origin,
        credential: .init(current: current) { _ in
          writes += 1
          return true
        }
      )
    }
    // Not published yet: the matching credential alone isn't readiness.
    publish(current: access)
    #expect(writes == 1)
    let profile = StyleProfile(name: "Formal", instructions: "Use formal language.")
    StyleProfileStore(defaults: defaults).save(profile)
    publish(current: access)
    #expect(writes == 1)
    #expect(store.read(KeyboardPreferences.self, forKey: KeyboardPreferences.key)?.profiles == [profile])
    publish(current: KeyboardAccess(key: "old", origin: origin))
    #expect(writes == 2)
    #expect(ready)
  }

  @Test("every blocker revokes access and leaves the keyboard disabled", arguments: Blocker.allCases)
  func revoke(_ blocker: Blocker) {
    store.write(KeyboardPreferences(defaults: defaults), forKey: KeyboardPreferences.key)
    if blocker != .consent { AIConsent.grant(in: defaults) }
    if blocker != .missing { apiKey.save("old") }
    if blocker == .rejected {
      apiKey.rejectionRecorder()(CredentialFingerprint("old"))
      apiKey.refreshStatus()
    }
    var revoked = false
    store.publishKeyboardAccess(
      defaults: defaults,
      microphoneGranted: blocker != .microphone,
      apiKey: apiKey,
      origin: origin,
      credential: .init(current: nil) { access in
        #expect(!ready)
        revoked = access == nil
        return false
      }
    )
    #expect(revoked)
    #expect(!ready)
  }

  @Test("publishKeyboardPreferences syncs style, shortcut, and sound edits while leaving unpublished keyboards off")
  func livePreferencesSync() {
    let profile = StyleProfile(name: "Formal", instructions: "Use formal language.")
    StyleProfileStore(defaults: defaults).save(profile)
    defaults.set("chime", forKey: SoundPackStore.defaultsKey)

    // Unpublished keyboard stays off until full access + consent publish it.
    store.publishKeyboardPreferences(defaults: defaults)
    #expect(!ready)

    // Once published, subsequent edits sync without touching Keychain.
    store.write(KeyboardPreferences(defaults: freshDefaults()), forKey: KeyboardPreferences.key)
    store.publishKeyboardPreferences(defaults: defaults)
    let synced = store.read(KeyboardPreferences.self, forKey: KeyboardPreferences.key)
    #expect(synced?.profiles == [profile])
    #expect(store.defaults.string(forKey: SoundPackStore.defaultsKey) == "chime")
  }
}
