/// An opaque stand-in for a credential, so a refusal can say which key it was
/// for without carrying the key itself in an error that may be logged.
///
/// Two fingerprints are equal exactly when their keys are, within this process:
/// it is a seeded hash, so it means nothing across launches and is never
/// persisted. `TranscriberError.credentialRejected` carries the one for the key
/// the refused request sent, and `APIKeyModel`'s rejection recorder compares it
/// with the key stored now, so a key saved while the refused request was in
/// flight isn't marked refused in its place (#592).
public struct CredentialFingerprint: Hashable, Sendable, CustomStringConvertible {
  private let value: Int

  /// Says what it is and nothing about the key: no hash in a log line.
  public var description: String { "CredentialFingerprint" }

  public init(_ credential: String) {
    var hasher = Hasher()
    hasher.combine(credential)
    value = hasher.finalize()
  }

  // Written out rather than synthesized: periphery can't see a synthesized
  // conformance read `value`, and flags it as assign-only.
  public static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.value == rhs.value
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(value)
  }
}
