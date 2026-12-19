// mutate-not-target: Upload failure races release and cancellation across two queue turns.
// A request that fails while the user is still recording — offline, a refused
// key, a rate limit, a 5xx at open — ended the dictation only at key-up, the one
// place the upload's result used to be read (`awaitUpload`). The transcriber
// already fails fast; this is what notices. Split from `+Pipeline`, which owns the
// rest of the upload lifecycle, for the lint file-length budget.
//
// No retry and no replay: the dictation still fails (there is no copy of the
// audio to retry with — see the settled decisions), just while the user can still
// stop talking.
extension DictationSession {
  /// Watches `request` — the one `startUpload` just opened — for a failure that
  /// lands while the phase is still `.recording`, and ends the recording then
  /// rather than at key-up.
  ///
  /// Unstructured, like the request: it has to outlive `performPress`'s turn.
  /// Weakly held, so a dropped session isn't kept alive by a request it no longer
  /// waits for. A request that succeeds (only possible once the feed has ended,
  /// i.e. after release) or that ends after release is left to `awaitUpload`.
  func watchForEarlyFailure(of request: Task<DictationTranscript, any Error>) {
    Task { [weak self] in
      guard case .failure(let error) = await request.result else {
        return
      }
      await self?.requestFailed(request, error: error)
    }
  }

  /// Takes a queue turn for the failure only while it can still matter: the
  /// recording is live and `request` is still its upload. Checked first on this
  /// turn so a request that failed after release — the common case, which
  /// `awaitUpload` reports — doesn't put a no-op on the command queue.
  private func requestFailed(_ request: Task<DictationTranscript, any Error>, error: any Error) async {
    guard isRecording(with: request) else {
      return
    }
    await enqueue { await self.endRecordingForFailedRequest(request, error: error) }
  }

  /// On the command queue, so the mic teardown below can't interleave with a
  /// press, release or cancel, and a key-up queued meanwhile runs after it and
  /// drops out on `performRelease`'s `.recording` guard.
  private func endRecordingForFailedRequest(_ request: Task<DictationTranscript, any Error>, error: any Error) async {
    // Re-checked on the queue turn: a release or cancel that ran ahead of it
    // moved the phase, or replaced or cleared the upload.
    //
    // A cancel wins, as in `performRelease`/`awaitUpload`. A cancel clears
    // `upload` before it touches the mic (`discardCapture`), so a request it
    // tore down never gets this far; a cancel *recorded* but not yet run is left
    // to its own queue turn, which ends the recording as `.cancelled`.
    guard isRecording(with: request), !cancelRequested else {
      return
    }
    // The producer refusing a body below `RecordingLimits.minPCMBytes` is the
    // release path's quiet `.idle`, not a failure (`awaitUpload`); left to it.
    if case TranscriberError.audioTooShort = error {
      return
    }
    await discardCapture()
    // A cancel that landed while the mic was coming down: honoured as the
    // user's, never repainted red.
    if consumeCancelRequest() {
      return
    }
    // Through `setPhase`, so `errors.jsonl` gets it once, the pill turns red and
    // the `.recording` edge ends (the stop cue, media resume). The press is still
    // the current one — this runs on the queue, with its recording live.
    // A refused key — the likeliest early failure — is the setup blocker
    // `.apiKeyRejected`, not a red `.sttFailed` (`transcriptionFailure`).
    setPhase(.failed(.transcriptionFailure(error)))
  }

  /// Whether the session is recording and `request` is still that recording's upload.
  private func isRecording(with request: Task<DictationTranscript, any Error>) -> Bool {
    phase == .recording && upload == request
  }
}
