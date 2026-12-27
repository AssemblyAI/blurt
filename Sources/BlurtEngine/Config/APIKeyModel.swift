public import Observation

/// A shell's API-key surface, shared by the Mac app and the iPhone app (one copy
/// each, kept in step by hand, until both were moved here). Owns the storage seam
/// (`APIKeyGateway`), the validate-then-save flow (`APIKeySubmission`), and the
/// observable `hasAPIKey` flag the setup and settings screens react to, and
/// whether the transcription service refused the key now stored
/// (`isKeyRejected`).
///
/// `@Observable` so views that only care about the key (the API-key step, the
/// wizard's readiness gate) observe *this* directly instead of reaching through
/// the coordinator. The validate-and-never-persist-an-unverified-key rules
/// themselves live in `APIKeySubmission`; this type just forwards and mirrors the
/// result into `hasAPIKey`.
@preconcurrency
@MainActor
@Observable
public final class APIKeyModel {
  /// Storage for the API key. Production hits the Keychain via `APIKeyStore`;
  /// UI tests inject an in-memory store so the real key is never touched.
  @ObservationIgnored private let keyStore: any APIKeyGateway
  /// The validate-then-save flow over `keyStore`. Carries the injected validator:
  /// the provider's real network check in production, an offline stub under UI
  /// testing — both through the one submit path, so there's no test-only branch
  /// here.
  @ObservationIgnored private let submission: APIKeySubmission
  /// The key the service last refused (in memory only), shared with the
  /// `@Sendable` readiness check and rejection recorder below.
  @ObservationIgnored private let rejected = RejectedKey()

  /// Whether an AssemblyAI API key is currently saved. Drives the wizard (which
  /// gates dictation on having a key) and the Settings UI.
  public private(set) var hasAPIKey: Bool

  /// Whether the transcription service refused the key now stored. Set when a
  /// dictation is refused for its key (`rejectionRecorder()`); false again
  /// once a different key is stored, or the stored one is saved, validated or
  /// renewed again. Never persisted: a relaunch trusts the key until the
  /// service refuses it again. The settings screens show
  /// `APIKeyDisplay.rejectedNote` while it holds.
  public private(set) var isKeyRejected = false

  /// Whether a key is saved that the service hasn't refused: what "connected"
  /// means.
  public var hasUsableKey: Bool { hasAPIKey && !isKeyRejected }

  /// The key currently stored, read through the gateway. The setup/settings
  /// API-key view reads this (rather than `APIKeyStore` directly) so a UI-test
  /// run sees the injected in-memory store instead of the real Keychain.
  public var current: String? { keyStore.current }

  /// The storage seam itself, handed to the Settings window's full-install reset
  /// (`InstallReset`) so the sweep deletes the key from the *injected* store —
  /// the in-memory one under UI testing — rather than reaching past this model
  /// to the production Keychain item. The reset owns that sweep and reports on
  /// it; `refreshStatus()` is how `hasAPIKey` catches up afterwards.
  public var storage: any APIKeyGateway { keyStore }

  /// `validateKey` is the provider's key check: a provider package supplies it
  /// (`BlurtAssemblyAI`'s `APIKeyModel(keyStore:)`), and UI tests inject an
  /// offline validator so the settings flow needs no network.
  ///
  /// The `hasKey` read below also loads the Keychain memo (`APIKeyStore.current`),
  /// so every later readiness check on the press→recording latency path is
  /// served from memory instead of paying a cold `SecItemCopyMatching`.
  @preconcurrency
  public init(
    keyStore: any APIKeyGateway = ProductionAPIKeyStore(),
    validateKey: @escaping @Sendable (String) async -> KeyValidation
  ) {
    self.keyStore = keyStore
    self.submission = APIKeySubmission(keyStore: keyStore, validate: validateKey)
    self.hasAPIKey = keyStore.hasKey
  }

  /// Deletes the stored key and refreshes `hasAPIKey`. For a sign-in whose
  /// connection ended (`AssemblyAIAccount`): that key was never the user's to
  /// keep. Returns whether the delete succeeded.
  @discardableResult
  public func clear() -> Bool {
    let cleared = keyStore.save(nil)
    rejected.forget()
    refreshStatus()
    return cleared
  }

  /// A `@Sendable` snapshot of the readiness gate for `DictationSession`: a press
  /// with no key saved fails fast as `.failed(.apiKeyMissing)`, and one whose
  /// stored key the service already refused as `.failed(.apiKeyRejected)`, both
  /// before any capture — so the next press doesn't record a whole utterance
  /// into a key known to be bad. Captures the (Sendable) store and refusal, not
  /// this main-actor model, so it can cross into the session's `@Sendable`
  /// closure.
  @preconcurrency
  public func readinessCheck() -> @Sendable () -> BlurtError? {
    { [keyStore, rejected] in
      guard keyStore.hasKey else {
        return .apiKeyMissing
      }
      return rejected.refuses { keyStore.current } ? .apiKeyRejected : nil
    }
  }

  /// A `@Sendable` callback for the host to call when the service refuses a
  /// dictation for its key — beside `KeyRejectionReporter`'s `onRejected`, and
  /// before anything there renews the key — with the fingerprint of the key the
  /// refused request sent. It remembers the key stored at that moment as
  /// refused if it is still that key, so `readinessCheck()` turns the next press
  /// away up front, then catches `isKeyRejected` up on the main actor. A key
  /// saved while the refused request was in flight stays trusted.
  @preconcurrency
  public func rejectionRecorder() -> @Sendable (CredentialFingerprint?) -> Void {
    { [keyStore, rejected, weak self] refused in
      rejected.record(keyStore.current, ifStill: refused)
      guard let self else {
        return
      }
      Task { @MainActor in self.refreshStatus() }
    }
  }

  /// Forgets a refusal of the stored key without changing it: for a sign-in
  /// renewal that was handed the same key back, which vouches for it as much
  /// as a new one would.
  public func keyWasRenewed() {
    rejected.forget()
    refreshStatus()
  }

  /// Saves the AssemblyAI API key and refreshes `hasAPIKey` so observers —
  /// including the wizard — react. Returns true only when a non-empty key is
  /// actually readable from Keychain after the write (`APIKeySubmission.save`
  /// owns that read-back rule).
  @discardableResult
  public func save(_ key: String) -> Bool {
    let saved = submission.save(key)
    // Whoever saves a key vouches for it, the same one included; a save that
    // didn't land left the refused key in place.
    if saved { rejected.forget() }
    refreshStatus()
    return saved
  }

  /// Re-reads the Keychain and updates `hasAPIKey`. The flag is otherwise only
  /// set at `init` and after `save` or `submit`, so it can drift out of sync with
  /// what's actually stored — e.g. an early-launch Keychain read fails (the item's
  /// ACL needs re-approval after a re-sign) before a later read succeeds. Calling
  /// this when the API-key UI appears keeps the readiness gate honest: a key that's
  /// already present flips `hasAPIKey` true, so the wizard advances to the ready
  /// screen instead of stranding the user on a setup step whose only control (a
  /// *changed*-key "Update") is disabled.
  ///
  /// It also catches `isKeyRejected` up with the store: a refused key replaced
  /// behind this model's back (a reset's direct write) is no longer refused.
  public func refreshStatus() {
    let hasKey = keyStore.hasKey
    if hasKey != hasAPIKey { hasAPIKey = hasKey }
    let isRejected = rejected.refuses { keyStore.current }
    if isRejected != isKeyRejected { isKeyRejected = isRejected }
  }

  /// Verifies `key` against AssemblyAI and saves it only when AssemblyAI
  /// actively accepts it (`.valid`) — `APIKeySubmission` owns (and unit-tests)
  /// that never-persist-an-unverified-key rule. Mirrors the outcome into
  /// `hasAPIKey` so the wizard/Settings UI reacts.
  public func submit(_ key: String) async -> APIKeySubmission.Outcome {
    let outcome = await submission.submit(key)
    // A key AssemblyAI just accepted is no longer known refused, even when it
    // is the one already stored.
    if outcome == .valid { rejected.forget() }
    refreshStatus()
    return outcome
  }
}
