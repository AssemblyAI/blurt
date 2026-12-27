import AssemblyAI
import Testing

@testable import BlurtEngine

/// The shells' API-key model over an in-memory store — never the real Keychain
/// — and a validator that answers without the network.
@Suite("API key model")
@MainActor
struct APIKeyModelTests {
  @Test("a key AssemblyAI accepts is saved and flips the flag; a rejected one is not saved")
  func submit() async {
    let store = InMemoryAPIKeyStore()
    let model = APIKeyModel(keyStore: store) { key in key == "good" ? .valid : .invalid }
    #expect(!model.hasAPIKey)
    #expect(await model.submit("bad") == .invalid)
    #expect(!model.hasAPIKey)
    #expect(store.current == nil)
    #expect(await model.submit("good") == .valid)
    #expect(model.hasAPIKey)
    #expect(store.current == "good")
  }

  @Test("the readiness gate reads the store as it is now; a refresh catches the flag up")
  func readiness() {
    let store = InMemoryAPIKeyStore()
    let model = APIKeyModel(keyStore: store) { _ in .valid }
    let check = model.readinessCheck()
    #expect(check() == .apiKeyMissing)
    #expect(!model.isKeyRejected)
    store.save("key")
    #expect(check() == nil)
    #expect(!model.hasAPIKey)
    model.refreshStatus()
    #expect(model.hasAPIKey)
  }

  @Test("save writes through the injected store, unvalidated, and flips the flag")
  func save() {
    let store = InMemoryAPIKeyStore()
    let model = APIKeyModel(keyStore: store) { _ in .invalid }
    #expect(model.save("typed"))
    #expect(model.hasAPIKey)
    #expect(model.current == "typed")
    #expect(model.storage.current == "typed")
  }

  @Test("a refused key turns presses away until a key is saved, validated or renewed")
  func refusal() async {
    let store = InMemoryAPIKeyStore()
    let model = APIKeyModel(keyStore: store) { key in key == "good" ? .valid : .invalid }
    let check = model.readinessCheck()
    let recordRejection = model.rejectionRecorder()
    model.save("good")
    let good = CredentialFingerprint("good")

    recordRejection(good)
    #expect(check() == .apiKeyRejected)
    model.refreshStatus()
    #expect(model.isKeyRejected)
    #expect(model.hasAPIKey && !model.hasUsableKey)
    // Saving vouches for the key, even the same one.
    model.save("good")
    #expect(check() == nil)
    #expect(model.hasUsableKey)

    // A key AssemblyAI turns away again leaves the refusal standing; one it
    // accepts, the stored one included, ends it.
    recordRejection(good)
    #expect(await model.submit("bad") == .invalid)
    #expect(check() == .apiKeyRejected)
    #expect(await model.submit("good") == .valid)
    #expect(check() == nil)

    recordRejection(good)
    model.keyWasRenewed()
    #expect(check() == nil)
    #expect(!model.isKeyRejected)
  }

  @Test("a refusal names its key, so a key replaced behind the model's back is not refused")
  func refusalFollowsTheKey() {
    let store = InMemoryAPIKeyStore()
    let model = APIKeyModel(keyStore: store) { _ in .valid }
    let check = model.readinessCheck()
    model.save("refused")
    model.rejectionRecorder()(CredentialFingerprint("refused"))
    model.refreshStatus()
    #expect(model.isKeyRejected)

    store.save("replaced")
    #expect(check() == nil)
    model.refreshStatus()
    #expect(!model.isKeyRejected)
    // And back to no key at all: missing, not refused.
    store.save(nil)
    #expect(check() == .apiKeyMissing)
  }

  @Test("a refusal of a key replaced while its request was in flight leaves the new key trusted")
  func refusalOfAReplacedKey() {
    // A dictation goes out on key A; the user saves key B; then A is refused.
    // B must not be marked refused in A's place (#592).
    let model = APIKeyModel(keyStore: InMemoryAPIKeyStore()) { _ in .valid }
    let check = model.readinessCheck()
    model.save("key-a")
    model.save("key-b")
    model.rejectionRecorder()(CredentialFingerprint("key-a"))
    model.refreshStatus()
    #expect(check() == nil)
    #expect(!model.isKeyRejected)

    // A transcriber that can't name the key falls back to the stored one.
    model.rejectionRecorder()(nil)
    #expect(check() == .apiKeyRejected)
  }

  @Test("clear deletes the stored key and drops the flag")
  func clear() {
    let store = InMemoryAPIKeyStore()
    let model = APIKeyModel(keyStore: store) { _ in .valid }
    model.save("key")
    #expect(model.clear())
    #expect(!model.hasAPIKey)
    #expect(store.current == nil)
  }
}
