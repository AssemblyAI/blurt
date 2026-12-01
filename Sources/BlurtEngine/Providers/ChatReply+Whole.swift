extension ChatReply {
  /// The reply's text, when the model finished it: a reply cut off at the
  /// token cap is missing its end, and one with no text has nothing to use.
  func whole() throws -> String {
    guard !truncated else { throw GatewayReplyError.truncated }
    guard !text.allSatisfy(\.isWhitespace) else { throw GatewayReplyError.empty }
    return text
  }
}
