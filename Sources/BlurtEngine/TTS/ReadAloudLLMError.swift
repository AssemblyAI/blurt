import Foundation

/// Why read-aloud's listening rewrite (`ReadAloudLLM.rewriteForListening`) was
/// refused, and the selection is read verbatim instead. A failure every gateway
/// client shares is a `GatewayReplyError`.
enum ReadAloudLLMError: Error, Equatable, LocalizedError {
  /// The rewrite stopped at `max_tokens`, part-way through the selection.
  case truncated
  /// The rewrite is too much longer than the input to be a rewrite of it.
  case implausible

  var errorDescription: String? {
    switch self {
    case .truncated:
      "The LLM Gateway's rewrite was cut short."

    case .implausible:
      "The LLM Gateway's rewrite didn't match the selection."
    }
  }
}
