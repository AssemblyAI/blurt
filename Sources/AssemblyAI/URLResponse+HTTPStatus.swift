import Foundation

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

extension URLResponse {
  /// The HTTP status, or 0 when the transport answered with something that
  /// isn't an HTTP response. Zero is outside every range a client accepts, so a
  /// response nobody can read the status of fails like any other refusal and is
  /// never taken for a success.
  var httpStatus: Int {
    (self as? HTTPURLResponse)?.statusCode ?? 0
  }
}

extension HTTPTransport {
  /// `data(for:delegate:)`, answered as the status (`httpStatus`) and the body —
  /// the shape every buffered client reads its response in, before mapping the
  /// status to its own outcome.
  func send(
    _ request: URLRequest,
    delegate: (any URLSessionTaskDelegate)? = nil
  ) async throws -> (status: Int, body: Data) {
    let (body, response) = try await data(for: request, delegate: delegate)
    return (response.httpStatus, body)
  }
}
