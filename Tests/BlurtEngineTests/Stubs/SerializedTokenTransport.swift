import Foundation
import Synchronization

@testable import AssemblyAI
@testable import BlurtEngine

/// Tracks overlapping token refreshes and holds the first two refresh calls on
/// separate gates so concurrency tests can verify serialization deterministically.
final class SerializedTokenTransport: HTTPTransport, Sendable {
  let inner: FakeHTTPTransport
  let firstGate = Gate()
  let secondGate = Gate()
  let maxInFlight = Mutex(0)
  let refreshTokensSeen = Mutex<[String]>([])
  private let inFlight = Mutex(0)
  private let calls = Mutex(0)

  init(inner: FakeHTTPTransport) {
    self.inner = inner
  }

  func data(for request: URLRequest) async throws -> (Data, URLResponse) {
    let body = String(bytes: request.httpBody ?? Data(), encoding: .utf8) ?? ""
    guard request.url == testOAuthConfiguration.tokenURL, body.contains("refresh_token=") else {
      return try inner.data(for: request)
    }
    if let pair = body.split(separator: "&").first(where: { $0.hasPrefix("refresh_token=") }) {
      let token = String(pair.dropFirst("refresh_token=".count))
      refreshTokensSeen.withLock { $0.append(token) }
    }
    let current = inFlight.withLock { count in
      count += 1
      return count
    }
    maxInFlight.withLock { $0 = max($0, current) }
    let index = calls.withLock { count in
      count += 1
      return count
    }
    if index == 1 {
      await firstGate.enter()
    } else if index == 2 {
      await secondGate.enter()
    }
    defer { inFlight.withLock { $0 -= 1 } }
    return try inner.data(for: request)
  }

  func upload(
    for request: URLRequest,
    streaming body: AsyncThrowingStream<Data, any Error>,
    delegate: (any URLSessionTaskDelegate)?
  ) async throws -> (Data, URLResponse) {
    try await inner.upload(for: request, streaming: body, delegate: delegate)
  }
}
