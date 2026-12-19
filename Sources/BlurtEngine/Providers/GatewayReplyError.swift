import Foundation

/// A chat reply no client can use, whatever it asked for (`ChatReply.whole()`).
enum GatewayReplyError: Error, Equatable, LocalizedError {
  /// A reply with no usable text in it.
  case empty
  /// The reply stopped at the token cap, part-way through.
  case truncated

  var errorDescription: String? {
    switch self {
    case .empty:
      "The service returned an empty response. Try again."

    case .truncated:
      "The response was incomplete. Try a shorter request."
    }
  }
}
