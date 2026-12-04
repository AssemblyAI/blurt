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
    let untilDue = session.renewalDue.timeIntervalSince(now())
    return min(max(untilDue, Self.shortestRenewalSleep), Self.longestRenewalSleep)
  }

  /// Dictation refused the stored key (expired early, deleted by an admin, a
  /// revoked connection). Renews at once rather than when due, so the next
  /// dictation has a working key, or the account notices the connection is
  /// over. At most once per `rejectedKeyRenewalSpacing`; nothing to do for a
  /// pasted key.
  public func keyWasRejected() async {
    let rejectedAt = now()
    if let lastForcedRenewal, rejectedAt.timeIntervalSince(lastForcedRenewal) < Self.rejectedKeyRenewalSpacing {
      return
    }
    let load = store.load
    guard !signingOut, load.session != nil else {
      return
    }
    lastForcedRenewal = rejectedAt
    await renewIfDue(force: true, load: load)
  }

  /// Refreshes and re-exchanges when `SignInSession.isRenewalDue` says so, or
  /// at once with `force`. A refused refresh or exchange means the connection is
  /// over (revoked from the dashboard, the member removed, the refresh token
  /// lapsed), so the key and session go and the row offers sign-in again. An
  /// unreachable server, or an unreadable session item, changes nothing; the next
  /// check tries again. `load` is a read of the item the caller already made; nil
  /// reads it now. Returns whether a renewal ran (this one, or one already in
  /// flight), so `runRenewal` knows its read is stale.
  @discardableResult
  func renewIfDue(force: Bool = false, load: SignInStore.Load? = nil) async -> Bool {
    guard !signingOut else {
      return false
    }
    if let renewal {
      await renewal.value
      return true
    }
    guard let session = (load ?? store.load).session,
      force || session.isRenewalDue(now: now(), hasKey: apiKey.current != nil)
    else {
      return false
    }
    let task = Task { await renew(session) }
    renewal = task
    await task.value
    renewal = nil
    return true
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

  private func renew(_ session: SignInSession) async {
    guard let client else {
      return
    }
    let started = generation
    do throws(OAuthClient.Failure) {
      let (tokens, refreshed) = try await refresh(session, with: client, generation: started)
      guard var renewed = refreshed else {
        return
      }
      let key = try await client.apiKey(accessToken: tokens.accessToken)
      guard generation == started else {
        return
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
        return
      }
      store.save(renewed)
      status = .signedIn(email: renewed.email)
    } catch .unreachable {
      return
    } catch {
      if generation == started { forget() }
    }
  }
}
