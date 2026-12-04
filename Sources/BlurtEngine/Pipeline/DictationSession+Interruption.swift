// A capture that ends on its own mid-dictation (issue #551): the device
// disconnected or stopped delivering after the press went live. The session
// releases it — what was captured is already streamed and worth having — and
// the dictation ends with a notice naming the device instead of a `● REC` pill
// over a dead mic. Split from `DictationSession.swift` for the lint
// file-length budget, like the other `+` files.
extension DictationSession {
  /// The session's half of watching for interruptions: which capture a report
  /// belongs to, and the one noted for a press until its dictation ends.
  struct CaptureWatch {
    /// One interruption, noted against the press whose capture it ended.
    struct Noted {
      let press: PressContext
      let interruption: CaptureInterruption
    }

    /// Bumped per press, so a report from an earlier capture — in flight while
    /// that one was released and the next went live — can't end this one.
    var capture = 0
    var noted: Noted?
  }

  /// Registers this press's interruption handler with the mic, ahead of the
  /// bring-up. Clears what an earlier dictation noted, so it can't outlive it.
  func watchCaptureForInterruption() async {
    captureWatch.capture &+= 1
    captureWatch.noted = nil
    let capture = captureWatch.capture
    await mic.onInterruption { [weak self] interruption in
      await self?.captureInterrupted(interruption, capture: capture)
    }
  }

  /// Rewrites the phase a dictation ends in when its capture was interrupted,
  /// called by `setPhase` for every transition; other phases pass through.
  ///
  /// The endings that would otherwise read as a clean outcome are the ones
  /// rewritten: `.pasted` and `.noTarget` (the words before the drop were sent
  /// and landed), and `.idle` (too little was captured, or nothing was heard).
  /// A failure, a cancel or a hand-back keeps its own phase — a hand-back
  /// carries the transcript to the host, which a failure would drop. Any
  /// terminal phase for the press ends the note.
  ///
  /// A failure rather than a notice beside `.pasted`, so the pill shows the
  /// device's sentence (`.error(message:notice:)`, as for the silent mic) and
  /// the developer-mode error log records the drop apart from a key-up.
  func notingInterruption(_ requested: PipelinePhase, for press: PressContext?) -> PipelinePhase {
    guard requested.isTerminal, let noted = captureWatch.noted, noted.press === press else {
      return requested
    }
    captureWatch.noted = nil
    let sentRecording: Bool
    switch requested {
    case .pasted, .noTarget:
      sentRecording = true

    case .idle:
      sentRecording = false

    case .failed, .cancelled, .handedBack, .connecting, .recording, .transcribing, .injecting:
      return requested
    }
    let error = MicCaptureError.captureInterrupted(noted.interruption, sentRecording: sentRecording)
    return .failed(.audioCaptureFailed(underlying: error))
  }

  /// Queues the release like a key-up, so it runs in order with the press,
  /// release and cancel around it.
  private func captureInterrupted(_ interruption: CaptureInterruption, capture: Int) async {
    await enqueue { await self.performInterruptedRelease(interruption, capture: capture) }
  }

  /// Releases the live capture, noting why. Drops out when the report is for an
  /// earlier capture, or this one already left `.recording` — the user's own
  /// release or cancel got there first.
  private func performInterruptedRelease(_ interruption: CaptureInterruption, capture: Int) async {
    guard capture == captureWatch.capture, phase == .recording, let press = pressContext else {
      return
    }
    captureWatch.noted = CaptureWatch.Noted(press: press, interruption: interruption)
    await performRelease()
  }
}
