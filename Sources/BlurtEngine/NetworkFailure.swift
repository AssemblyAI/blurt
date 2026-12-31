import Foundation

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

/// Plain-language diagnosis of a network or upstream failure, shared across the
/// Mac overlay pill, Mac Library recovery copy, and the iPhone keyboard toolbar.
/// Owned in the engine so every surface speaks consistently and is unit-tested.
public enum NetworkFailure: Equatable, Sendable {
  /// Device has no internet route (Airplane Mode, Wi-Fi/cellular off).
  case offline
  /// Request or socket stopped making progress and timed out.
  case timedOut
  /// Connection dropped mid-transfer or couldn't be established (DNS, TLS, reset).
  case connectionLost
  /// Captive portal or proxy returned a non-JSON or malformed response.
  case unexpectedResponse
  /// Service asked the client to slow down (HTTP 429).
  case rateLimited
  /// Service is temporarily unavailable (HTTP 5xx or status 0).
  case serviceUnavailable

  private static let offlineCodes: Set<URLError.Code> = [
    .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff,
  ]

  private static let connectionLostCodes: Set<URLError.Code> = [
    .networkConnectionLost, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed,
    .cannotLoadFromNetwork, .secureConnectionFailed, .serverCertificateUntrusted,
    .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid,
    .clientCertificateRejected, .clientCertificateRequired,
  ]

  /// Short structured notice for the Mac overlay pill: concise enough to read
  /// in a glance, with a 3-second dwell and full diagnostics on hover/VoiceOver.
  public var pillNotice: PillNotice {
    switch self {
    case .offline:
      PillNotice(subject: "No", predicate: "connection")

    case .timedOut:
      PillNotice(subject: "Connection", predicate: "timed out")

    case .connectionLost:
      PillNotice(subject: "Connection", predicate: "lost")

    case .unexpectedResponse:
      PillNotice(subject: "Unexpected", predicate: "response")

    case .rateLimited:
      PillNotice(subject: "Service", predicate: "busy")

    case .serviceUnavailable:
      PillNotice(subject: "Service", predicate: "unavailable")
    }
  }

  // periphery:ignore - public for the iOS keyboard (App/BlurtiOS), which the Mac scan doesn't index.
  /// Actionable status-bar copy for the iPhone keyboard toolbar.
  public var keyboardMessage: String {
    switch self {
    case .offline:
      "No internet connection. Try again."

    case .timedOut:
      "Connection timed out. Try again."

    case .connectionLost:
      "Connection lost. Try again."

    case .unexpectedResponse:
      "Unexpected response. Check your connection."

    case .rateLimited:
      "Too many requests. Try again shortly."

    case .serviceUnavailable:
      "Service temporarily unavailable. Try again."
    }
  }

  /// Recovery copy for Mac Library file transcription and transcript transforms.
  public var recoveryMessage: String {
    switch self {
    case .offline:
      "Check your internet connection and try again."

    case .timedOut:
      "The connection timed out. Check your internet connection and try again."

    case .connectionLost:
      "The connection was lost. Check your internet connection and try again."

    case .unexpectedResponse:
      "Received an unexpected response. Check your Wi-Fi or proxy and try again."

    case .rateLimited:
      "Too many requests. Wait a moment and try again."

    case .serviceUnavailable:
      "AssemblyAI is temporarily unavailable. Try again in a moment."
    }
  }

  /// Classifies any network, transport, decoding, or provider-reported error,
  /// returning nil for non-network failures (permissions, invalid key, etc.).
  public static func classify(_ error: any Error) -> Self? {
    if let providerError = error as? any NetworkFailureProviding, let classified = providerError.networkFailure {
      return classified
    }
    if let urlError = error as? URLError {
      if offlineCodes.contains(urlError.code) {
        return .offline
      }
      if urlError.code == .timedOut {
        return .timedOut
      }
      if connectionLostCodes.contains(urlError.code) {
        return .connectionLost
      }
    }
    if error is POSIXError {
      return .connectionLost
    }
    if error is DecodingError {
      return .unexpectedResponse
    }
    return nil
  }
}
