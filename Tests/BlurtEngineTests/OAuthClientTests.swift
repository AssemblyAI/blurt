import Foundation
import Testing

@testable import AssemblyAI

/// A configuration on placeholder hosts; nothing here reaches the network.
let testOAuthConfiguration = OAuthConfiguration(
  clientID: "connected-app-test-client",
  authorizeURL: URL(literal: "https://example.com/dashboard/oauth/authorize"),
  tokenURL: URL(literal: "https://auth.example.com/v1/oauth2/token"),
  apiKeyURL: URL(literal: "https://example.com/api/v2/oauth/api-key"),
  revokeURL: URL(literal: "https://example.com/api/v2/oauth/api-key/revoke"),
  redirectURI: URL(literal: "com.assemblyai.blurt://oauth/callback")
)

/// An unsigned JWT carrying `claims`, shaped like the ID token the token
/// endpoint returns.
func unsignedJWT(_ claims: [String: String]) -> String {
  let payload = (try? JSONSerialization.data(withJSONObject: claims)) ?? Data()
  return "eyJhbGciOiJub25lIn0.\(OAuthAuthorization.base64URL(Array(payload))).sig"
}

@Suite("OAuth client")
struct OAuthClientTests {
  /// One token-endpoint response and the failure a refresh must throw for it.
  struct TokenFailureCase: Sendable, CustomTestStringConvertible {
    let name: String
    let status: Int
    let body: Data
    let expected: OAuthClient.Failure
    var testDescription: String { "\(status): \(name)" }
  }

  static let tokenFailureCases: [TokenFailureCase] = [
    TokenFailureCase(
      name: "invalid_grant is a refusal",
      status: 400,
      body: json(["error": "invalid_grant"]),
      expected: .rejected
    ),
    TokenFailureCase(
      name: "an unauthorized invalid_grant is a refusal",
      status: 401,
      body: json(["error": "invalid_grant"]),
      expected: .rejected
    ),
    TokenFailureCase(
      name: "invalid_client is a refusal",
      status: 401,
      body: json(["error": "invalid_client"]),
      expected: .rejected
    ),
    TokenFailureCase(
      name: "a server error is unreachable",
      status: 500,
      body: json(["error": "invalid_grant"]),
      expected: .unreachable
    ),
    TokenFailureCase(
      name: "a garbage success body is unreachable",
      status: 200,
      body: Data("nope".utf8),
      expected: .unreachable
    ),
    // A 400 that doesn't name a dead credential is not a refusal.
    TokenFailureCase(
      name: "invalid_request is not a refusal",
      status: 400,
      body: json(["error": "invalid_request"]),
      expected: .unreachable
    ),
    TokenFailureCase(
      name: "unsupported_grant_type is not a refusal",
      status: 400,
      body: json(["error": "unsupported_grant_type"]),
      expected: .unreachable
    ),
    TokenFailureCase(
      name: "an HTML error page is not a refusal",
      status: 400,
      body: Data("<html>".utf8),
      expected: .unreachable
    ),
  ]

  private static func form(_ request: URLRequest) -> [String: String] {
    let body = String(bytes: request.httpBody ?? Data(), encoding: .utf8) ?? ""
    var fields: [String: String] = [:]
    for pair in body.split(separator: "&") {
      let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
      fields[parts[0]] = parts.count > 1 ? parts[1].removingPercentEncoding : ""
    }
    return fields
  }

  private func client(_ transport: FakeHTTPTransport) -> OAuthClient {
    OAuthClient(configuration: testOAuthConfiguration, transport: transport, userAgent: "Blurt/test")
  }

  @Test("the code exchange posts the code, verifier and redirect, and reads the tokens")
  func codeExchange() async throws {
    let auth = OAuthAuthorization(configuration: testOAuthConfiguration)
    let idToken = unsignedJWT(["email": "member@example.com"])
    let transport = FakeHTTPTransport { request in
      let form = Self.form(request)
      guard request.url == testOAuthConfiguration.tokenURL, request.httpMethod == "POST",
        request.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded",
        request.value(forHTTPHeaderField: "User-Agent") == "Blurt/test",
        form["grant_type"] == "authorization_code", form["code"] == "the-code",
        form["code_verifier"] == auth.codeVerifier, form["client_id"] == "connected-app-test-client",
        form["redirect_uri"] == "com.assemblyai.blurt://oauth/callback"
      else {
        return (400, Data())
      }
      return (200, json(["access_token": "at", "refresh_token": "rt", "id_token": idToken]))
    }
    let tokens = try await client(transport).tokens(for: auth, code: "the-code")
    #expect(tokens == OAuthClient.Tokens(accessToken: "at", refreshToken: "rt", idToken: idToken))
    #expect(tokens.email == "member@example.com")
  }

  @Test("a refresh posts the refresh token; a response without one keeps none")
  func refresh() async throws {
    let transport = FakeHTTPTransport { request in
      let form = Self.form(request)
      guard form["grant_type"] == "refresh_token", form["refresh_token"] == "r+t/="
      else {
        return (400, Data())
      }
      return (200, json(["access_token": "fresh"]))
    }
    let tokens = try await client(transport).refresh("r+t/=")
    #expect(tokens == OAuthClient.Tokens(accessToken: "fresh", refreshToken: nil, idToken: nil))
  }

  @Test(
    "only a dead credential is a refusal; 5xx, garbage and other errors are unreachable",
    arguments: tokenFailureCases)
  func tokenFailures(_ c: TokenFailureCase) async {
    let transport = FakeHTTPTransport { _ in (c.status, c.body) }
    await #expect(throws: c.expected) { try await client(transport).refresh("rt") }
  }

  @Test("The refusal log skips successes and includes only error fields for failures")
  func refusalLog() {
    let body = json(["error": "invalid_grant", "detail": "Expired", "access_token": "unused"])
    #expect(OAuthClient.refusalReason(status: 200, data: body) == nil)
    #expect(OAuthClient.refusalReason(status: 299, data: body) == nil)
    #expect(OAuthClient.refusalReason(status: 400, data: body) == "error=invalid_grant detail=Expired")
    #expect(OAuthClient.refusalReason(status: 503, data: Data()) == "-")
  }

  @Test("a refresh that can't reach the token endpoint is unreachable")
  func tokenOffline() async {
    let offline = FakeHTTPTransport.failing(with: URLError(.notConnectedToInternet))
    await #expect(throws: OAuthClient.Failure.unreachable) { try await client(offline).refresh("rt") }
  }

  @Test("the exchange sends the bearer token and reads the key and its expiry")
  func exchange() async throws {
    let transport = FakeHTTPTransport { request in
      guard request.url == testOAuthConfiguration.apiKeyURL, request.httpMethod == "POST",
        request.value(forHTTPHeaderField: "Authorization") == "Bearer at"
      else {
        return (401, Data())
      }
      return (200, json(["api_key": "key-1", "api_key_expires_at": "2026-11-01T00:00:00Z"]))
    }
    let key = try await client(transport).apiKey(accessToken: "at")
    #expect(key == OAuthClient.ConnectionKey(apiKey: "key-1", expiresAt: Date(timeIntervalSince1970: 1_793_491_200)))
    #expect(key.rotatesAt == nil)
  }

  @Test("the exchange reads when the key rotates, when the server says")
  func exchangeRotatesAt() async throws {
    let transport = FakeHTTPTransport { _ in
      (
        200,
        json([
          "api_key": "key-1", "api_key_expires_at": "2026-11-01T00:00:00Z",
          "api_key_rotates_at": "2026-10-30T00:00:00Z",
        ])
      )
    }
    let key = try await client(transport).apiKey(accessToken: "at")
    #expect(key.rotatesAt == Date(timeIntervalSince1970: 1_793_491_200 - 2 * 86_400))
  }

  @Test("an expiry with fractional seconds parses; a missing or odd one is nil")
  func expiryParsing() {
    #expect(OAuthClient.date(from: "2026-11-01T00:00:00.500Z") == Date(timeIntervalSince1970: 1_793_491_200.5))
    // A numeric offset and microseconds, as Python's isoformat() writes them.
    #expect(OAuthClient.date(from: "2026-11-01T01:00:00+01:00") == Date(timeIntervalSince1970: 1_793_491_200))
    let micro = OAuthClient.date(from: "2026-11-01T00:00:00.123456+00:00")
    #expect(micro.map { abs($0.timeIntervalSince1970 - 1_793_491_200.123) < 0.001 } == true)
    #expect(OAuthClient.date(from: "soon") == nil)
  }

  @Test("the exchange's 401 is a refusal, 403 carries its reason, anything else is unreachable")
  func exchangeFailures() async {
    let unauthorized = FakeHTTPTransport { _ in (401, Data()) }
    await #expect(throws: OAuthClient.Failure.rejected) { try await client(unauthorized).apiKey(accessToken: "at") }

    let scope = FakeHTTPTransport { _ in
      (403, json(["error": "insufficient_scope", "error_description": "missing aai:api"]))
    }
    await #expect(throws: OAuthClient.Failure.forbidden("missing aai:api")) {
      try await client(scope).apiKey(accessToken: "at")
    }

    let detail = FakeHTTPTransport { _ in (403, json(["detail": "Key disabled"])) }
    await #expect(throws: OAuthClient.Failure.forbidden("Key disabled")) {
      try await client(detail).apiKey(accessToken: "at")
    }

    let bare = FakeHTTPTransport { _ in (403, Data()) }
    await #expect(throws: OAuthClient.Failure.forbidden(nil)) { try await client(bare).apiKey(accessToken: "at") }

    let blankKey = FakeHTTPTransport { _ in (200, json(["api_key": " "])) }
    await #expect(throws: OAuthClient.Failure.unreachable) { try await client(blankKey).apiKey(accessToken: "at") }

    let down = FakeHTTPTransport { _ in (503, Data()) }
    await #expect(throws: OAuthClient.Failure.unreachable) { try await client(down).apiKey(accessToken: "at") }
  }

  @Test("revoke succeeds on 2xx; 401 is a refusal; 503 (grant revoke failed) is unreachable")
  func revoke() async throws {
    let ok = FakeHTTPTransport { request in
      guard request.url == testOAuthConfiguration.revokeURL, request.httpMethod == "POST",
        request.value(forHTTPHeaderField: "Authorization") == "Bearer at"
      else {
        return (404, Data())
      }
      return (204, Data())
    }
    try await client(ok).revoke(accessToken: "at")

    let unauthorized = FakeHTTPTransport { _ in (401, Data()) }
    await #expect(throws: OAuthClient.Failure.rejected) { try await client(unauthorized).revoke(accessToken: "at") }
    let down = FakeHTTPTransport { _ in (503, Data()) }
    await #expect(throws: OAuthClient.Failure.unreachable) { try await client(down).revoke(accessToken: "at") }
  }

  @Test("A base64url payload regains exactly the missing padding and the standard alphabet")
  func payloadPadding() {
    // Foundation can decode excess padding, so check the conversion itself.
    #expect(OAuthClient.Tokens.paddedBase64("-_8A") == "+/8A")
    #expect(OAuthClient.Tokens.paddedBase64("-_8") == "+/8=")
    #expect(OAuthClient.Tokens.paddedBase64("-w") == "+w==")
  }

  @Test("the ID token's email is read when present, nil otherwise")
  func email() {
    func tokens(_ idToken: String?) -> OAuthClient.Tokens {
      OAuthClient.Tokens(accessToken: "at", refreshToken: nil, idToken: idToken)
    }
    let token = unsignedJWT(["email": "abc@b.co"])
    #expect(tokens(token).email == "abc@b.co")
    // Displaying the email needs only the payload, even when the signature field is empty.
    #expect(tokens(token.replacingOccurrences(of: ".sig", with: ".")).email == "abc@b.co")
    #expect(tokens(unsignedJWT(["sub": "member"])).email == nil)
    #expect(tokens("not-a-jwt").email == nil)
    #expect(tokens("a.%%%.c").email == nil)
    #expect(tokens(nil).email == nil)
  }
}
