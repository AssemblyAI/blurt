#if canImport(os)
  import os
#endif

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

  /// Logs the structured round-trip timing line (`audioMs`, `postSpeechMs`,
  /// `wallMs`) shared by the HTTP streaming and WebSocket preview paths.
  func logRoundTrip<Value>(label: String, sampleRate: Int, progress: UploadProgress, round: Timed<Value>) {
    let audioMs = Self.durationMs(ofPCMBytes: progress.audioBytes, rate: sampleRate)
    // `wallMs` spans the recording too, because the request opens with it — so
    // on its own it says nothing about how long the user waited.
    // `postSpeechMs` is that number: last audio frame handed to the upload
    // until the transcript landed, the one to compare against the service's
    // own `post_speech_ms`.
    let postSpeechMs = progress.lastFrameAt.map { (round.finished - $0).dictationMilliseconds }
    log.info(
      """
      \(label, privacy: .public) audioMs=\(audioMs, privacy: .public) \
      postSpeechMs=\(postSpeechMs ?? -1, format: .fixed(precision: 0), privacy: .public) \
      wallMs=\(round.elapsedMs, format: .fixed(precision: 0), privacy: .public)
      """
    )
  }
}
