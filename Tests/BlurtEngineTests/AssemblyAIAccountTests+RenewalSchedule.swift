import Foundation
import Synchronization
import Testing

@testable import AssemblyAI
@testable import BlurtAssemblyAI
@testable import BlurtEngine

// When the account renews: on the server's rotation time, sleeping until then,
// at once when dictation refuses the key, and never in a loop.
extension AssemblyAIAccountTests {
  @Test("runRenewal sleeps until the renewal is due, renews, and stops when cancelled")
  func runRenewal() async throws {
    let account = try await signedIn()
    let testClock = TestClock()
    let loop = Task { await account.runRenewal(clock: testClock) }
    advanceToRenewal()
    // The first check ran before the date moved to the renewal, or after:
    // either way, advancing virtual time past the longest sleep drives one more.
    for _ in 0..<50 where server.state.withLock({ $0.refreshTokensSeen }).isEmpty {
      testClock.advance(by: .seconds(AssemblyAIAccount.longestRenewalSleep))
      await Task.yield()
    }
    #expect(server.state.withLock { $0.refreshTokensSeen } == ["rt-1"])
    loop.cancel()
    await loop.value
  }

  @Test("the loop sleeps until the renewal is due, within the shortest and longest sleep")
  func nextRenewalCheck() async throws {
    let signedOut = account()
    #expect(signedOut.nextRenewalCheck() == AssemblyAIAccount.longestRenewalSleep)

    let account = try await signedIn()
    // The fake key expires weeks away: the longest sleep, then look again.
    #expect(account.nextRenewalCheck() == AssemblyAIAccount.longestRenewalSleep)
    let due = try #require(sessions.session).renewalDue
    clock.advance(due.timeIntervalSince(clock.now) - 3_600)
    #expect(account.nextRenewalCheck() == 3_600)
    clock.advance(7_200)
    #expect(account.nextRenewalCheck() == AssemblyAIAccount.shortestRenewalSleep)
  }

  @Test("a rejected key renews at once, at most once per spacing, and only for a sign-in")
  func keyWasRejected() async throws {
    keyStore.save("pasted")
    let pasted = account()
    await pasted.keyWasRejected()
    #expect(server.state.withLock { $0.refreshTokensSeen }.isEmpty)

    let account = try await signedIn()
    await account.keyWasRejected()
    #expect(server.state.withLock { $0.refreshTokensSeen } == ["rt-1"])
    await account.keyWasRejected()
    #expect(server.state.withLock { $0.refreshTokensSeen }.count == 1)
    clock.advance(AssemblyAIAccount.rejectedKeyRenewalSpacing)
    await account.keyWasRejected()
    #expect(server.state.withLock { $0.refreshTokensSeen } == ["rt-1", "rt-2"])
  }

  @Test("the renewal a refused key forces ends the refusal, with a new key or the same one")
  func renewalForgetsTheRefusal() async throws {
    // Otherwise a signed-in user stays turned away at press until relaunch.
    let account = try await signedIn()
    let check = account.apiKey.readinessCheck()
    let recordRejection = account.apiKey.rejectionRecorder()
    // A refusal of the key stored at the time, as the transcriber names it.
    let refuseStoredKey = { [keyStore] in recordRejection(keyStore.current.map(CredentialFingerprint.init)) }

    refuseStoredKey()
    #expect(check() == .apiKeyRejected)
    server.state.withLock { $0.apiKey = "next-key" }
    await account.keyWasRejected()
    #expect(keyStore.current == "next-key")
    #expect(check() == nil)
    #expect(!account.apiKey.isKeyRejected)

    refuseStoredKey()
    #expect(check() == .apiKeyRejected)
    clock.advance(AssemblyAIAccount.rejectedKeyRenewalSpacing)
    await account.keyWasRejected()
    #expect(keyStore.current == "next-key")
    #expect(check() == nil)
    #expect(!account.apiKey.isKeyRejected)
  }

  @Test("a rejected key whose connection was ended signs the account out")
  func keyWasRejectedEndsTheConnection() async throws {
    let account = try await signedIn()
    server.state.withLock { $0.exchangeStatus = 403 }
    await account.keyWasRejected()
    #expect(account.status == .signedOut)
    #expect(keyStore.current == nil)
  }

  @Test("renewal is scheduled for when the server says the key rotates")
  func schedulesFromRotatesAt() async throws {
    server.state.withLock { $0.rotatesAt = "2026-10-25T00:00:00Z" }
    _ = try await signedIn()
    #expect(sessions.session?.renewalDue == Date(timeIntervalSince1970: 1_793_491_200 - 7 * 86_400))
  }

  @Test("a renewal that brings back the same key waits for its expiry, not a minute")
  func loopGuard() async throws {
    // The fake server never rotates early and doesn't say when it rotates.
    let account = try await signedIn()
    let expiry = Date(timeIntervalSince1970: 1_793_491_200)
    advanceToRenewal()
    await account.renewIfDue()
    #expect(server.state.withLock { $0.refreshTokensSeen } == ["rt-1"])
    #expect(sessions.session?.renewalDue == expiry)
    #expect(account.nextRenewalCheck() == AssemblyAIAccount.longestRenewalSleep)

    // At expiry the same key again (a server that won't rotate at all): a day out.
    clock.advance(expiry.timeIntervalSince(clock.now))
    await account.renewIfDue()
    #expect(sessions.session?.renewalDue == clock.now.addingTimeInterval(SignInSession.unknownExpiryInterval))
  }

  @Test("a transient failure during keyWasRejected schedules a short retry and allows recovery without cooldown")
  func keyWasRejectedRecoversAfterUnreachable() async throws {
    let account = try await signedIn()
    let check = account.apiKey.readinessCheck()
    let recordRejection = account.apiKey.rejectionRecorder()
    recordRejection(keyStore.current.map(CredentialFingerprint.init))
    server.state.withLock { $0.exchangeStatus = 503 }

    await account.keyWasRejected()
    #expect(check() == .apiKeyRejected)
    #expect(account.apiKey.isKeyRejected)
    #expect(account.nextRenewalCheck() == AssemblyAIAccount.shortestRenewalSleep)

    server.state.withLock { state in
      state.exchangeStatus = 200
      state.apiKey = "next-key"
    }
    await account.keyWasRejected()
    #expect(keyStore.current == "next-key")
    #expect(check() == nil)
    #expect(!account.apiKey.isKeyRejected)
  }

  @Test("an in-flight scheduled renewal does not swallow a forced key-rejection renewal")
  func keyWasRejectedRunsAfterInFlightRenewal() async throws {
    let gate = Gate()
    let gated = GatedTransport(inner: server.transport, gate: gate)
    let testClock = clock
    let account = AssemblyAIAccount(
      configuration: testOAuthConfiguration,
      apiKey: APIKeyModel(keyStore: keyStore) { _ in .valid },
      store: sessions,
      transport: gated
    ) { testClock.now }
    #expect(try await signIn(account) == .signedIn)

    advanceToRenewal()
    gated.armed.withLock { $0 = true }
    let scheduled = Task { _ = await account.renewIfDue() }
    await gate.waitUntilEntered()

    account.apiKey.rejectionRecorder()(keyStore.current.map(CredentialFingerprint.init))
    let forced = Task { await account.keyWasRejected() }
    await Task.yield()
    gate.allowToFinish()

    await scheduled.value
    await forced.value
    #expect(server.state.withLock { $0.refreshTokensSeen } == ["rt-1", "rt-2"])
    #expect(!account.apiKey.isKeyRejected)
  }

  @Test("signing out and back in clears the forced-renewal cooldown for the new session")
  func forcedRenewalCooldownClearsAcrossSessions() async throws {
    let account = try await signedIn()
    await account.keyWasRejected()
    #expect(server.state.withLock { $0.refreshTokensSeen } == ["rt-1"])
    #expect(await account.signOut() == nil)

    server.state.withLock { state in
      state.codeGrantRefreshToken = "rt-new"
      state.apiKey = "second-key"
    }
    #expect(try await signIn(account) == .signedIn)
    await account.keyWasRejected()
    #expect(server.state.withLock { $0.refreshTokensSeen } == ["rt-1", "rt-2", "rt-new"])
  }

  @Test("concurrent forced renewals serialize without reusing a rotated refresh token")
  func concurrentForcedRenewalsSerialize() async throws {
    let nextToken = Mutex(2)
    let inner = FakeHTTPTransport { request in
      guard request.url == testOAuthConfiguration.tokenURL else {
        return (200, json(["api_key": "next-key", "api_key_expires_at": "2026-11-01T00:00:00Z"]))
      }
      let body = String(bytes: request.httpBody ?? Data(), encoding: .utf8) ?? ""
      let token =
        body.contains("authorization_code")
        ? "rt-1"
        : nextToken.withLock { current in
          defer { current += 1 }
          return "rt-\(current)"
        }
      return (
        200,
        json(["access_token": "at", "id_token": unsignedJWT(["email": "member@example.com"]), "refresh_token": token])
      )
    }
    let gated = SerializedTokenTransport(inner: inner)
    let testClock = clock
    let account = AssemblyAIAccount(
      configuration: testOAuthConfiguration,
      apiKey: APIKeyModel(keyStore: keyStore) { _ in .valid },
      store: sessions,
      transport: gated
    ) { testClock.now }
    #expect(try await signIn(account) == .signedIn)

    advanceToRenewal()
    let scheduled = Task { _ = await account.renewIfDue() }
    await gated.firstGate.waitUntilEntered()
    let forcedOne = Task { _ = await account.renewIfDue(force: true) }
    let forcedTwo = Task { _ = await account.renewIfDue(force: true) }
    await Task.yield()
    gated.firstGate.allowToFinish()

    await gated.secondGate.waitUntilEntered()
    let signOutTask = Task { await account.signOut() }
    await Task.yield()
    gated.secondGate.allowToFinish()

    await scheduled.value
    await forcedOne.value
    await forcedTwo.value
    #expect(await signOutTask.value == nil)
    #expect(gated.maxInFlight.withLock { $0 } == 1)
    let tokens = gated.refreshTokensSeen.withLock { $0 }
    #expect(tokens == ["rt-1", "rt-2", "rt-3"])
    #expect(account.status == .signedOut)
  }
}
