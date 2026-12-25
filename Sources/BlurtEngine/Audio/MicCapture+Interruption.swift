import os

// The capture actor's side of a live capture ending on its own (issue #551):
// arming the recorder's watch, and telling the host. Split from
// `MicCapture.swift` for the lint file-length budget; hardware-bound glue like
// the actor itself, with the wording and the stall rule in the pure
// `CaptureInterruption`.
extension MicCapture {
  /// Sets what is told when a capture `start()` installs ends on its own —
  /// see `MicCaptureProtocol.onInterruption`. One handler, replaced by the
  /// next call; it is only ever called for the capture that is active.
  @preconcurrency
  public func onInterruption(_ handler: @escaping @Sendable (CaptureInterruption) async -> Void) {
    interruptionHandler = handler
  }

  /// Arms `recorder`'s watch, called by `start()` in the turn it installs the
  /// recorder — so there is no window in which the capture is live and
  /// unwatched, and none in which a stop could precede the arming.
  ///
  /// The recorder is named by identity, not captured: it holds this closure,
  /// so capturing it would be a cycle, and identity is all the check below
  /// needs.
  func watchForInterruption(of recorder: CaptureSessionRecorder, transportType: UInt32?) {
    let recorderID = ObjectIdentifier(recorder)
    recorder.watchForInterruption { [weak self] reason in
      Task {
        await self?.captureInterrupted(reason, recorderID: recorderID, transportType: transportType)
      }
    }
  }

  /// Finishes any lingering Bluetooth tail-capture teardown, then builds the
  /// next recorder off-actor and confirms the bring-up was not abandoned.
  func buildRecorder(pinnedUID: String?, since generation: Int) async throws -> CaptureSessionRecorder {
    await finishLingeringStop()
    try checkStillWanted(since: generation, stage: "the previous capture teardown")
    let recorder: CaptureSessionRecorder
    do {
      recorder = try await CaptureSessionRecorder.make(pinnedUID: pinnedUID)
    } catch MicCaptureError.openStalled {
      try checkStillWanted(since: generation, stage: "the session build")
      throw MicCaptureError.openStalled
    }
    try checkStillWanted(since: generation, stage: "the session build")
    return recorder
  }

  /// Stops `recorder`, waiting out Bluetooth `linger` while tracking the task
  /// so a fresh `start()` or `cancelCapture()` cuts the linger short and
  /// finishes teardown before opening another capture session.
  func stopRecorder(_ recorder: CaptureSessionRecorder, linger: Duration) async -> Int {
    guard linger > .zero else {
      return recorder.stopAndReadByteCount()
    }
    let sleep = Task<Void, Never> {
      _ = try? await Task.sleep(for: linger)
    }
    let finished = Task {
      await sleep.value
      return recorder.stopAndReadByteCount()
    }
    lingeringStop = LingeringStop(sleep: sleep, finished: finished)
    let byteCount = await finished.value
    if lingeringStop?.finished == finished {
      lingeringStop = nil
    }
    return byteCount
  }

  private func finishLingeringStop() async {
    guard let pending = lingeringStop else {
      return
    }
    pending.sleep.cancel()
    _ = await pending.finished.value
    if lingeringStop?.finished == pending.finished {
      lingeringStop = nil
    }
  }

  /// Logs the interruption and tells the host — but only while that recorder
  /// is still the active one. A signal that lands after a stop or cancel
  /// detached it (the Bluetooth tail linger keeps a recorder running past
  /// key-up, and a stop's own teardown can raise one) belongs to a capture
  /// that already ended the ordinary way, and reporting it would end the next.
  ///
  /// Leaves the recorder running: the host decides how the capture ends —
  /// `DictationSession` releases it, so what was captured is still sent, and
  /// `stop()` then tears it down as usual.
  private func captureInterrupted(
    _ reason: CaptureInterruption.Reason,
    recorderID: ObjectIdentifier,
    transportType: UInt32?
  ) async {
    guard let recorder = activeRecorder, ObjectIdentifier(recorder) == recorderID else {
      return
    }
    let interruption = CaptureInterruption(reason: reason, deviceName: recorder.deviceName)
    let summary = interruption.logSummary(deliveredFrames: recorder.deliveredFrames, transportType: transportType)
    Self.logger.error("\(summary, privacy: .public)")
    await interruptionHandler?(interruption)
  }
}
