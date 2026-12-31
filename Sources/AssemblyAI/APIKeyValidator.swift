public import Foundation

#if canImport(FoundationNetworking)
  public import FoundationNetworking
#endif

/// Verifies an AssemblyAI API key with one cheap authenticated request.
///
/// Hits `GET /v2/transcript?limit=1` (list transcripts): it requires a valid key
/// but returns nothing billable. The setup wizard uses this to give the user real
/// "this key works" feedback before advancing, instead of silently accepting a
/// wrong key that would only fail later during dictation.
public struct APIKeyValidator: Sendable {
  /// Outcome of a validation attempt.
  public enum Result: Sendable, Equatable {
    /// AssemblyAI accepted the key.
    case valid
    /// AssemblyAI rejected the key: a 400, 401, 403 or 422 — a bad, malformed,
    /// or unauthorized key. Other 4xx say nothing about the key and report
    /// `.unreachable` (see `validate`).
    case invalid
    /// Couldn't reach AssemblyAI, or got a transient/server status (network
    /// failure, 408, 429, 5xx) — couldn't determine whether the key is good.
    /// Distinct from `.invalid` so the caller can tell the user it's a
    /// connectivity problem (retry when online), not a rejected key. The key is
    /// not saved on this outcome.
    case unreachable
  }

  /// The host the check's `/v2` route is on, unless the caller names another.
  public static let defaultBaseURL = APIHost.main
  /// Bounds the check on a blackholed network so setup doesn't stall for
  /// `URLRequest`'s 60 s default before telling the user AssemblyAI couldn't
  /// be reached.
  static let timeout: TimeInterval = 15

  private let baseURL: URL
  private let transport: any HTTPTransport
  private let userAgent: String?

  /// - Parameter userAgent: identifies the calling app (Blurt passes
  ///   `Blurt/<version> (…)`), so a key this endpoint rejects can be traced to
  ///   the build that asked. Nil sends URLSession's default.
  public init(
    baseURL: URL = Self.defaultBaseURL,
    transport: any HTTPTransport = URLSession.shared,
    userAgent: String? = nil
  ) {
    self.baseURL = baseURL
    self.transport = transport
    self.userAgent = userAgent
  }

  public func validate(_ key: String) async -> Result {
    guard let trimmed = key.trimmedNonEmpty() else {
      return .invalid
    }

    let url = baseURL.appending(path: "v2/transcript")
      .appending(queryItems: [URLQueryItem(name: "limit", value: "1")])
    var request = URLRequest(url: url, timeoutInterval: Self.timeout)
    request.httpMethod = "GET"
    // The caller's agent (Blurt sends the one its dictation requests carry), so
    // a key this endpoint rejects can be traced to the build that asked.
    request.authorize(apiKey: trimmed, userAgent: userAgent)

    do {
      // A response that isn't HTTP reads as status 0, and falls to `.unreachable`.
      switch try await transport.send(request).status {
      case 200..<300:
        return .valid

      // Only the statuses that actually mean "this credential was rejected" or
      // "this key is malformed" may report `.invalid`, because `.invalid` HARD
      // BLOCKS setup: `APIKeySubmission.submit` refuses to persist the key, so the
      // user can't finish onboarding with a key that works fine for dictation.
      // A blanket `400..<500` also caught the cases that say nothing about the key
      // — AssemblyAI retiring or moving this endpoint (404/405/410), or a corporate
      // proxy or captive portal interposing its own block page (451) — and told the
      // user their good key was rejected. Everything else falls through to
      // `.unreachable`, the outcome designed for "couldn't determine".
      // 403 stays on the rejected side: AssemblyAI answers an authenticated request
      // it won't serve with it, which is a verdict on the credential.
      case 401, 403, 400, 422:
        return .invalid

      // 5xx and anything unexpected: server-side / can't determine — report
      // unreachable so the user retries rather than seeing a false rejection.
      default:
        return .unreachable
      }
    } catch {
      return .unreachable
    }
  }
}
