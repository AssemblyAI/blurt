import Foundation
import Synchronization
import Testing

@testable import AssemblyAI
@testable import BlurtAssemblyAI
@testable import BlurtEngine

/// A signed-in key dictates against the host its sign-in configured; anything
/// else goes to production.
@Suite("Dictation origin")
struct DictationOriginTests {
  /// Records the host of every request it answers.
  private final class Hosts: Sendable {
    let seen = Mutex<[String]>([])
    var transport: FakeHTTPTransport {
      FakeHTTPTransport { [self] request in
        seen.withLock { $0.append(request.url?.host() ?? "?") }
        return (200, json(["text": "hi"]))
      }
    }
  }

  private static let sandbox = URL(literal: "https://dictation.sandbox.example.com")

  @MainActor
  @Test("an account transcriber follows the current origin for uploads and warm-up")
  func transcriberFollowsTheOrigin() async throws {
    let hosts = Hosts()
    let keys = InMemoryAPIKeyStore()
    keys.save("key")
    let account = AssemblyAIAccount(
      infoDictionary: [:], apiKey: APIKeyModel(keyStore: keys) { _ in .valid }, store: .inMemory()
    )
    let origin = account.dictationOrigin
    let transcriber = account.makeTranscriber(transport: hosts.transport)

    _ = try await collectTranscript(transcriber)
    origin.set(Self.sandbox)
    await transcriber.warmUp()
    _ = try await collectTranscript(transcriber)
    origin.set(nil)
    _ = try await collectTranscript(transcriber)

    #expect(
      hosts.seen.withLock { $0 } == [
        "dictation.assemblyai.com", "dictation.sandbox.example.com", "dictation.sandbox.example.com",
        "dictation.assemblyai.com",
      ])
  }

  @Test("the setting parses like the other sign-in URLs, and is optional")
  func setting() {
    let key = OAuthConfiguration.InfoKey.dictationOrigin
    #expect(
      OAuthConfiguration.blurtDictationOrigin(infoDictionary: [key: "https://dictation.sandbox.example.com"])
        == Self.sandbox)
    #expect(OAuthConfiguration.blurtDictationOrigin(infoDictionary: [key: "http://localhost:8080"]) != nil)
    for unset: Any in ["", " ", "http://dictation.example.com", 42] {
      #expect(OAuthConfiguration.blurtDictationOrigin(infoDictionary: [key: unset]) == nil)
    }
    #expect(OAuthConfiguration.blurtDictationOrigin(infoDictionary: [:]) == nil)
  }
}

extension AssemblyAIAccountTests {
  @Test("the account's dictation origin is its host while signed in, and nil once signed out")
  func dictationOriginFollowsSignIn() async throws {
    let host = URL(literal: "https://dictation.sandbox.example.com")
    let clock = clock
    func account() -> AssemblyAIAccount {
      AssemblyAIAccount(
        configuration: testOAuthConfiguration,
        apiKey: APIKeyModel(keyStore: keyStore) { _ in .valid },
        dictationHost: host,
        store: sessions,
        transport: server.transport
      ) { clock.now }
    }
    let first = account()
    #expect(first.dictationOrigin.current == nil)

    let auth = try #require(first.beginSignIn())
    let callback = try #require(URL(string: "com.assemblyai.blurt://oauth/callback?code=c&state=\(auth.state)"))
    #expect(await first.completeSignIn(auth, callback: callback) == .signedIn)
    #expect(first.dictationOrigin.current == host)

    // A relaunch reads the stored session and starts on the sign-in's host.
    #expect(account().dictationOrigin.current == host)

    #expect(await first.signOut() == nil)
    #expect(first.dictationOrigin.current == nil)
  }

  @Test("a rejected pasted key blocks the next press even without a sign-in")
  func transcriberRecordsRefusal() async {
    keyStore.save("pasted")
    let account = account(configured: false)
    let refused = FakeHTTPTransport { _ in (401, Data()) }
    let transcriber = account.makeTranscriber(transport: refused)
    await #expect(throws: TranscriberError.credentialRejected(CredentialFingerprint("pasted"))) {
      _ = try await collectTranscript(transcriber)
    }
    #expect(account.apiKey.readinessCheck()() == .apiKeyRejected)
  }

  @Test("a refused upload forces renewal through the account that made it")
  func transcriberRenews() async throws {
    let account = try await signedIn()
    server.state.withLock { $0.apiKey = "replacement" }
    let refused = FakeHTTPTransport { _ in (401, Data()) }
    let transcriber = account.makeTranscriber(transport: refused)
    await #expect(throws: TranscriberError.credentialRejected(CredentialFingerprint("connection-key"))) {
      _ = try await collectTranscript(transcriber)
    }
    try await waitUntil { keyStore.current == "replacement" }
    #expect(account.apiKey.readinessCheck()() == nil)
  }

  @Test("a sign-in that configures no dictation host leaves dictation on production")
  func noDictationHost() async throws {
    let account = try await signedIn()
    #expect(account.status != .signedOut)
    #expect(account.dictationOrigin.current == nil)
  }
}
