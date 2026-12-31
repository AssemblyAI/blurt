/// Provider errors whose failure maps onto one of `NetworkFailure`'s
/// user-facing network diagnoses (HTTP 429, 5xx, malformed captive-portal
/// bodies, TTS timeouts). Conforming in the provider package keeps
/// `BlurtEngine` free of provider imports while both shells speak the same
/// plain-language copy.
public protocol NetworkFailureProviding: Error {
  var networkFailure: NetworkFailure? { get }
}
