import Foundation
import Synchronization
import Testing

@testable import AssemblyAI
@testable import BlurtEngine

/// Per-instance `HTTPTransport` fake for the HTTP-client suites: answers each
/// request from a closure, or fails every request with a transport error.
/// Replaces the old process-global `MockURLProtocol`, so those suites need
/// neither `.serialized` ordering nor a shared responder reset — each test wires
/// its own transport into the client under test.
final class FakeHTTPTransport: HTTPTransport, Sendable {
  private let responder: @Sendable (URLRequest) -> (Int, Data)
  private let transportError: (any Error & Sendable)?
  /// Every chunk of the last streamed upload body, concatenated. The streamed
  /// body is observable in a way the old `Data` one never was through a
  /// `URLProtocol` mock, so the multipart framing the transcriber writes can be
  /// asserted end to end rather than only through its builders.
  private let uploaded = Mutex(Data())
  /// Whether `data(for:delegate:)` tells the task delegate a body went out —
  /// half of it, then all — as `URLSession` reports a real upload's bytes.
  private let reportsBodyProgress: Bool

  /// The bytes the client streamed as the request body.
  var uploadedBody: Data { uploaded.withLock { $0 } }

  /// `responder` maps each request to an HTTP status and JSON body.
  /// `reportingBodyProgress`: see `reportsBodyProgress`.
  init(reportingBodyProgress: Bool = false, _ responder: @escaping @Sendable (URLRequest) -> (Int, Data)) {
    self.responder = responder
    self.transportError = nil
    self.reportsBodyProgress = reportingBodyProgress
  }

  private init(transportError: any Error & Sendable) {
    self.responder = { _ in (500, Data()) }
    self.transportError = transportError
    self.reportsBodyProgress = false
  }

  /// Every request fails with `error` (simulates offline / DNS / timeout), so a
  /// client's `catch` path can be exercised without a response.
  static func failing(with error: any Error & Sendable) -> FakeHTTPTransport {
    FakeHTTPTransport(transportError: error)
  }

  func data(for request: URLRequest) throws -> (Data, URLResponse) {
    try respond(to: request)
  }

  func data(
    for request: URLRequest,
    delegate: (any URLSessionTaskDelegate)?
  ) throws -> (Data, URLResponse) {
    if reportsBodyProgress, let delegate, let length = request.httpBody?.count {
      let task = URLSession.shared.dataTask(with: request)
      for sent in [length / 2, length] {
        delegate.urlSession?(
          URLSession.shared,
          task: task,
          didSendBodyData: 0,
          totalBytesSent: Int64(sent),
          totalBytesExpectedToSend: Int64(length)
        )
      }
    }
    return try respond(to: request)
  }

  func upload(
    for request: URLRequest,
    streaming body: AsyncThrowingStream<Data, any Error>,
    delegate _: (any URLSessionTaskDelegate)?
  ) async throws -> (Data, URLResponse) {
    // Drain the body before answering, the way a real upload does: the producer
    // writes the closing boundary only once the frames finish, so a fake that
    // replied without reading would never exercise that half of the request.
    for try await chunk in body {
      uploaded.withLock { $0.append(chunk) }
    }
    return try respond(to: request)
  }

  private func respond(to request: URLRequest) throws -> (Data, URLResponse) {
    if let transportError { throw transportError }
    let (status, body) = responder(request)
    guard let url = request.url,
      let response = HTTPURLResponse(
        url: url,
        statusCode: status,
        httpVersion: nil,
        headerFields: ["Content-Type": "application/json"]
      )
    else { throw URLError(.badURL) }
    return (body, response)
  }
}

/// A chat-completions body with one choice, the shape the LLM Gateway answers.
func completion(_ content: String?, finishReason: String = "stop") -> Data {
  var message: [String: Any] = ["role": "assistant"]
  if let content { message["content"] = content }
  let body: [String: Any] = [
    "request_id": "test", "choices": [["message": message, "finish_reason": finishReason]],
  ]
  return (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
}

/// JSON-encodes a string dictionary into a canned mock response body.
func json(_ object: [String: String]) -> Data {
  (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
}
