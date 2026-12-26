// mutate-not-target: roughly half its mutants either wedge gated concurrency tests until timeout or flip equivalent load-cache and stale-generation return flags.
import AssemblyAI
import BlurtEngine
public import Foundation
import os

// Renewal: keeping a signed-in connection's key current, and the bounds it
// schedules within.
extension AssemblyAIAccount {
  /// The longest `runRenewal` sleeps between checks. A renewal is normally
  /// due days away, and the loop sleeps until then; the cap bounds how long a
  /// sign-in made while it sleeps waits for its schedule, and how far a
  /// changed system clock can throw it.
  public static let longestRenewalSleep: TimeInterval = 24 * 60 * 60
  /// The shortest: a renewal that keeps failing (offline) retries no faster.
  public static let shortestRenewalSleep: TimeInterval = 60
  /// How soon `runRenewal` looks again at a session item it couldn't read (a
  /// locked Keychain): soon enough that a key due in the meantime still
  /// renews, and the status catches up once the Keychain unlocks.
  public static let unreadableSessionRecheck: TimeInterval = 5 * 60
  /// A rejected key renews at once, but no more often than this, so repeated
  /// dictation failures can't hammer the token endpoint.
  public static let rejectedKeyRenewalSpacing: TimeInterval = 15 * 60

  /// Renews when due and otherwise sleeps until the next renewal is, until
  /// cancelled. The shell starts it once at launch. The default clock keeps
  /// counting while the Mac sleeps, so a renewal that fell due during sleep
  /// runs on wake.
  public func runRenewal<C: Clock<Duration>>(clock: C = ContinuousClock()) async {
    while !Task.isCancelled {
      // One read of the item per pass, and a second only after a renewal
      // rewrote it. A session item that was unreadable at launch shows as
      // signed out (and dictates to production) until something re-reads it.
      let load = store.load
      updateStatus(from: load)
      let renewed = await renewIfDue(load: load)
      let next = nextRenewalCheck(for: renewed ? store.load : load)
      do { try await clock.sleep(for: .seconds(next)) } catch { return }
    }
  }

  /// Seconds until `runRenewal` should look again: until the session's
  /// renewal is due, within the shortest and longest sleep. Signed out, or a
  /// build that can't renew, the longest; unreadable, `unreadableSessionRecheck`.
  /// `load` is a read of the item the caller already made; nil reads it now.
  func nextRenewalCheck(for load: SignInStore.Load? = nil) -> TimeInterval {
    guard client != nil else {
      return Self.longestRenewalSleep
    }
    let session: SignInSession
    switch load ?? store.load {
    case .session(let stored):
      session = stored

    case .empty:
      return Self.longestRenewalSleep

    case .unavailable:
      return Self.unreadableSessionRecheck
    }
    if apiKey.isKeyRejected {
      return Self.shortestRenewalSleep
    }
    let untilDue = session.renewalDue.timeIntervalSince(now())
    return min(max(untilDue, Self.shortestRenewalSleep), Self.longestRenewalSleep)
  }

  /// Dictation refused the stored key (expired early, deleted by an admin, a
  /// revoked connection). Renews at once rather than when due, so the next
  /// dictation has a working key, or the account notices the connection is
  /// over. At most once per `rejectedKeyRenewalSpacing` once the server has
  /// answered; nothing to do for a pasted key.
  public func keyWasRejected() async {
    apiKey.refreshStatus()
    let rejectedAt = now()
    if let lastForcedRenewal, rejectedAt.timeIntervalSince(lastForcedRenewal) < Self.rejectedKeyRenewalSpacing {
      return
    }
    let load = store.load
    guard !signingOut, load.session != nil else {
      return
    }
    let started = generation
    lastForcedRenewal = rejectedAt
    let reachedServer = await runRenewalPass(force: true, load: load).reachedServer
    if !reachedServer, generation == started, lastForcedRenewal == rejectedAt {
      lastForcedRenewal = nil
    }
  }

  /// Refreshes and re-exchanges when `SignInSession.isRenewalDue` or a rejected
  /// key asks for it, or at once with `force`. A refused refresh or exchange
  /// means the connection is over (revoked from the dashboard, the member
  /// removed, the refresh token lapsed), so the key and session go and the row
  /// offers sign-in again. An unreachable server, or an unreadable session
  /// item, changes nothing; the next check tries again. `load` is a read of the
  /// item the caller already made; nil reads it now. Returns whether a renewal
  /// ran (this one, or one already in flight), so `runRenewal` knows its read
  /// is stale.
  @discardableResult
  func renewIfDue(force: Bool = false, load: SignInStore.Load? = nil) async -> Bool {
    await runRenewalPass(force: force, load: load).ran
  }

  private func runRenewalPass(
    force: Bool = false, load: SignInStore.Load? = nil
  ) async -> (ran: Bool, reachedServer: Bool) {
    guard !signingOut else {
      return (false, false)
    }
    var currentLoad = load
    while let active = renewal {
      let reached = await active.task.value
      // Another waiter may have started a replacement renewal while this call
      // was resuming; let that fresher pass finish before deciding.
      if renewal != nil {
        continue
      }
      // An in-flight renewal may have fetched the pre-revocation key or hit a
      // transient failure: run a forced pass afterwards with the latest session
      // so the rejected key isn't left unrenewed.
      guard force, !signingOut else {
        return (true, reached)
      }
      currentLoad = nil
    }
    guard let session = (currentLoad ?? store.load).session,
      force || apiKey.isKeyRejected || session.isRenewalDue(now: now(), hasKey: apiKey.current != nil)
    else {
      return (false, false)
    }
    let id = UUID()
    let task = Task {
      let reached = await renew(session)
      // Clear before task.value resumes waiters, and only if this run is still current.
      if renewal?.id == id { renewal = nil }
      return reached
    }
    renewal = (id, task)
    return (true, await task.value)
  }

  /// Refreshes `session`'s access token and stores a rotated refresh token
  /// before anything else can fail: the old one is dead, and presenting it
  /// again reads as reuse, which ends the grant. The session comes back nil,
  /// with nothing written, when a sign-in, sign-out or reset replaced it
  /// while the refresh was on the network (`generation` moved past `started`).
  func refresh(
    _ session: SignInSession, with client: OAuthClient, generation started: Int
  ) async throws(OAuthClient.Failure) -> (OAuthClient.Tokens, SignInSession?) {
    let tokens = try await client.refresh(session.refreshToken)
    guard generation == started else {
      return (tokens, nil)
    }
    var session = session
    if let rotated = tokens.refreshToken { session.refreshToken = rotated }
    session.email = tokens.email ?? session.email
    store.save(session)
    return (tokens, session)
  }

  private func renew(_ session: SignInSession) async -> Bool {
    guard let client else {
      return false
    }
    let started = generation
    do throws(OAuthClient.Failure) {
      let (tokens, refreshed) = try await refresh(session, with: client, generation: started)
      guard var renewed = refreshed else {
        return false
      }
      let key = try await client.apiKey(accessToken: tokens.accessToken)
      guard generation == started else {
        return false
      }
      renewed.keyExpiresAt = key.expiresAt
      renewed.keyRotatesAt = key.rotatesAt
      renewed.renewedAt = now()
      renewed.deferRenewalIfStillDue(now: renewed.renewedAt)
      // A key the Keychain refused isn't in place, so the stored dates must stay
      // the old key's: the session stays due and the next check tries again.
      if apiKey.current == key.apiKey {
        // The exchange handed back the key already stored: freshly vouched for,
        // so a dictation's refusal of it no longer turns presses away. A new key
        // clears that refusal by being saved.
        apiKey.keyWasRenewed()
      } else if !apiKey.save(key.apiKey) {
        Self.log.error("renewal couldn't store the connection's new key")
        return false
      }
      store.save(renewed)
      status = .signedIn(email: renewed.email)
      return true
    } catch .unreachable {
      return false
    } catch {
      if generation == started { forget() }
      return true
    }
  }
}
