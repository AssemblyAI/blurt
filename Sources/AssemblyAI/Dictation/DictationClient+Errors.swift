import Foundation

// How a failed response becomes an `AssemblyAIError`, out of the transport's
// file for the lint file-length budget.
extension DictationClient {
  /// Throws `AssemblyAIError.http` for a non-2xx status, carrying the
  /// service's own sentence. Shared by both requests, so a failed fallback
  /// surfaces *its* error in exactly the shape a failed live request does.
  ///
  /// A response that isn't HTTP arrives as status 0 (`httpStatus`) and fails
  /// here too: its body was once decoded as if it were a transcript.
  static func requireSuccess(status: Int, body data: Data) throws {
    guard (200..<300).contains(status) else {
      throw AssemblyAIError.http(status: status, message: ErrorResponse.message(in: data))
    }
  }

  /// Decodes a `DictationResponse` JSON payload or throws `malformedResponse`.
  static func decodeResponse(from data: Data) throws -> DictationResponse {
    guard let response = try? JSONDecoder().decode(DictationResponse.self, from: data) else {
      throw AssemblyAIError.malformedResponse
    }
    return response
  }
}
