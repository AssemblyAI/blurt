// How the dictation client times its requests for the latency lines, out of
// the transport's file for the lint file-length budget.
extension DictationClient {
  /// An operation's result and when it finished, from `timed`.
  struct Timed<Value> {
    let value: Value
    /// When the operation returned. Kept beside the span because the streaming
    /// request measures one more interval to it: from the last audio frame,
    /// the post-speech wait.
    let finished: ContinuousClock.Instant
    /// How long the operation took, in milliseconds.
    let elapsedMs: Double
  }

  /// Runs `operation`, and answers its result with when it finished and how
  /// long it took.
  static func timed<Value>(_ operation: () async throws -> Value) async rethrows -> Timed<Value> {
    let clock = ContinuousClock()
    let start = clock.now
    let value = try await operation()
    let finished = clock.now
    return Timed(value: value, finished: finished, elapsedMs: (finished - start).dictationMilliseconds)
  }
}
