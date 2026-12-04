import Foundation

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

extension URLRequest {
  /// A JSON `POST` to `url`, authorized as `authorize(apiKey:userAgent:)` does:
  /// the shape the TTS, LLM Gateway and async transcript routes share. Keys are sorted so a body is the same bytes twice.
  static func jsonPost(
    to url: URL,
    apiKey: String,
    userAgent: String?,
    timeout: TimeInterval,
    body: some Encodable
  ) throws -> URLRequest {
    var request = URLRequest(url: url, timeoutInterval: timeout)
    request.httpMethod = "POST"
    request.authorize(apiKey: apiKey, userAgent: userAgent)
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    request.httpBody = try encoder.encode(body)
    return request
  }

  /// Authorizes this request the way every AssemblyAI route takes it: the raw
  /// key in `Authorization` (no "Bearer"), and the calling app's agent when it
  /// names one. The SDK's one spelling of it.
  mutating func authorize(apiKey: String, userAgent: String?) {
    setValue(apiKey, forHTTPHeaderField: "Authorization")
    setUserAgent(userAgent)
  }

  /// Names the calling app in `User-Agent` when it names one — every SDK
  /// request, authorized by key or not, so none is the one the service can't
  /// attribute.
  mutating func setUserAgent(_ userAgent: String?) {
    if let userAgent {
      setValue(userAgent, forHTTPHeaderField: "User-Agent")
    }
  }
}
