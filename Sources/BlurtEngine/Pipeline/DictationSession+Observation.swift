import os

// Subscriptions, signposts and the shorthand for the current press.
extension DictationSession {
  /// Signposter for the latency-sensitive segments of a dictation. Emitted as
  /// os_signpost intervals so Instruments can time the hand-tuned hot paths
  /// live (mic/connection warm-up on press, the transcribe→paste round trip on
  /// release). `DictationPerformanceTests` guards the same paths with
  /// wall-clock budgets; these intervals are for interactive profiling.
  static let signposter = OSSignposter(
    subsystem: HostIdentity.current.subsystem, category: "DictationPipeline"
  )
  /// Signpost interval name for the press → `.recording` startup path.
  static let pressSignpostName: StaticString = "PressStart"
  /// Signpost interval name for the release → transcribe → inject hot path.
  static let pipelineSignpostName: StaticString = "TranscribeInject"

  /// Returns a live subscription to phase changes. The stream yields the current
  /// phase immediately, then every subsequent transition. Multiple streams can be
  /// active at once, so a debug view or test observer cannot disconnect the app's
  /// renderer.
  ///
  /// `alreadyShowing` is the phase the subscriber already renders: when the
  /// session is still at it, the opening yield is skipped. A coordinator that
  /// subscribes from an unstructured task takes commands meanwhile, so a
  /// replayed opening phase could land after a press it already accepted —
  /// a fresh session's `.idle`, which is terminal, ended the iPhone's first
  /// dictation that way (#413). Compared here, on the actor, as the
  /// subscription is taken, the stale phase is never queued; a phase the
  /// session moved to first still opens the stream.
  public func phaseStream(alreadyShowing shown: PipelinePhase? = nil) -> AsyncStream<PipelinePhase> {
    let (stream, continuation) = AsyncStream.makeStream(of: PipelinePhase.self)
    currentID += 1
    let id = currentID
    continuations[id] = continuation
    if phase != shown {
      continuation.yield(phase)
    }
    continuation.onTermination = { [weak self] _ in
      Task { await self?.clearContinuation(id) }
    }
    return stream
  }

  /// Clears the continuation for a stream that ended.
  private func clearContinuation(_ id: Int) {
    continuations[id] = nil
  }

  /// Returns a live subscription to revisable preview text while recording.
  /// Yields the current preview immediately unless it matches `alreadyShowing`,
  /// then every subsequent revision, and `""` whenever recording ends.
  public func previewStream(alreadyShowing shown: String? = nil) -> AsyncStream<String> {
    previewBroadcaster.subscribe(alreadyShowing: shown) { [weak self] id in
      Task { await self?.clearPreviewContinuation(id) }
    }
  }

  private func clearPreviewContinuation(_ id: Int) {
    previewBroadcaster.remove(id)
  }

  /// Applies a preview revision for `generation` if it still belongs to the
  /// active recording and the target field is not secure.
  func updateLivePreview(_ text: String, generation: Int, press: PressContext?) {
    guard generation == uploadGeneration, phase == .recording else {
      return
    }
    if press?.targetSecurity == .secure {
      previewBroadcaster.clear()
      return
    }
    previewBroadcaster.publish(text)
  }

  /// Sets the phase on behalf of the press in progress: a failure is logged
  /// against `pressContext`. Right for everything on the press side — the
  /// command queue holds the actor for that press, so no other press can have
  /// installed its own — and never used by the post-release pipeline, which
  /// names its press with `setPhase(_:for:)`.
  func setPhase(_ newPhase: PipelinePhase) {
    setPhase(newPhase, for: pressContext)
  }
}
