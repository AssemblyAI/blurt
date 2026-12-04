import Synchronization

/// The key the transcription service last refused, held in memory only
/// (`APIKeyModel` owns one). It names the refused key itself rather than holding
/// a bare flag, so the refusal stops applying as soon as a different key is
/// stored, by whatever path: a paste, a sign-in renewal, or a reset that writes
/// the store directly. A flag only an explicit call clears could strand a user
/// behind a key they had already replaced, the way a stale `hasKey` memo once did.
///
/// Locked rather than main-actor: the readiness check reads it from the
/// session's actor at press time, and a refusal is recorded from wherever the
/// transcriber's callback runs.
final class RejectedKey: Sendable {
  private let key = Mutex<String?>(nil)

  /// Remembers `current` — the key stored as the refusal arrived — as refused,
  /// if it is still the key the refused request sent (`refused`). A key saved
  /// while that request was in flight is a different key, so it isn't marked
  /// in the old one's place (#592). With no fingerprint (a transcriber that
  /// can't tell which key it sent), the stored key is the best guess.
  func record(_ current: String?, ifStill refused: CredentialFingerprint?) {
    if let refused, current.map(CredentialFingerprint.init) != refused {
      return
    }
    key.withLock { $0 = current }
  }

  /// Forgets any refusal: the stored key was vouched for again.
  func forget() {
    key.withLock { $0 = nil }
  }

  /// Whether the key `current` returns is the one refused. `current` is read
  /// only when a refusal is remembered, so the press path pays no extra key
  /// read in the usual case.
  func refuses(_ current: () -> String?) -> Bool {
    guard let refused = key.withLock({ $0 }) else {
      return false
    }
    return refused == current()
  }
}
