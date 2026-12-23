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
        defaults: defaults, microphoneGranted: true, apiKey: apiKey, origin: origin
      ) { access in
        #expect(!ready)
        written = access
        return succeeds
      }
      #expect(written == KeyboardAccess(key: "current", origin: origin))
      #expect(ready == succeeds)
    }
    let sound = unsafe store.defaults.string(forKey: SoundPackStore.defaultsKey)
    #expect(sound == "chime")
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
      defaults: defaults, microphoneGranted: blocker != .microphone, apiKey: apiKey, origin: origin
    ) { access in
      #expect(!ready)
      revoked = access == nil
      return false
    }
    #expect(revoked)
    #expect(!ready)
  }
}
