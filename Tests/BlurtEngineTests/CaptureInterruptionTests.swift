import Testing

@testable import BlurtEngine

/// The pure half of a live capture ending on its own: what the pill says, what
/// the log line carries, and the stall rule the recorder's watchdog applies.
/// The detection itself needs a real device (`CaptureSessionRecorder`).
@Suite("CaptureInterruption")
struct CaptureInterruptionTests {
  @Test("a disconnect names the device and says the recording was sent")
  func disconnectNoticeNamesTheDevice() {
    let interruption = CaptureInterruption(reason: .deviceDisconnected, deviceName: "AirPods Pro")
    let notice = interruption.pillNotice(sentRecording: true)
    #expect(notice.subject == "AirPods Pro")
    #expect(notice.text == "AirPods Pro disconnected — sent what was recorded")
  }

  @Test("nothing sent: no claim that it was", arguments: [true, false])
  func unsentNoticeMakesNoClaim(_ disconnected: Bool) {
    let reason: CaptureInterruption.Reason = disconnected ? .deviceDisconnected : .framesStalled
    let notice = CaptureInterruption(reason: reason, deviceName: nil).pillNotice(sentRecording: false)
    #expect(notice.subject == "The microphone")
    #expect(!notice.predicate.contains("sent"))
  }

  @Test("a stall and a runtime error read alike on the pill")
  func stallAndErrorShareWording() {
    let stalled = CaptureInterruption(reason: .framesStalled, deviceName: "USB Mic")
    let errored = CaptureInterruption(reason: .sessionError(code: -11_819), deviceName: "USB Mic")
    #expect(stalled.pillNotice(sentRecording: true) == errored.pillNotice(sentRecording: true))
    #expect(stalled.pillNotice(sentRecording: false).text == "USB Mic stopped sending audio")
  }

  @Test("the log line tells the three causes apart and carries the route")
  func logSummaryCarriesCauseAndRoute() {
    let disconnect = CaptureInterruption(reason: .deviceDisconnected, deviceName: "AirPods Pro")
      .logSummary(deliveredFrames: 32_000, transportType: 1_651_275_109)
    #expect(
      disconnect == "capture interrupted: device disconnected, device=AirPods Pro frames=32000 transport=1651275109")

    let error = CaptureInterruption(reason: .sessionError(code: nil), deviceName: nil)
      .logSummary(deliveredFrames: 0, transportType: nil)
    #expect(error == "capture interrupted: session runtime error nil, device=unknown frames=0 transport=nil")

    let stall = CaptureInterruption(reason: .framesStalled, deviceName: "X")
      .logSummary(deliveredFrames: 5, transportType: nil)
    #expect(stall.hasPrefix("capture interrupted: no frames for 1000 ms"))
  }

  @Test("the stall watch fires only once the count stands still for the timeout")
  func stallWatchNeedsTheFullTimeout() {
    let start = ContinuousClock.Instant.now
    var watch = CaptureInterruption.StallWatch(frames: 100, at: start)
    let almost = start.advanced(by: CaptureInterruption.stallTimeout - .milliseconds(1))
    // Read into locals: `#expect` captures its operands immutably, so a
    // mutating call can't sit inside one.
    let early = watch.observe(frames: 100, at: almost)
    let due = watch.observe(frames: 100, at: start.advanced(by: CaptureInterruption.stallTimeout))
    #expect(!early)
    #expect(due)
  }

  @Test("any new frame restarts the stall clock")
  func progressRestartsTheClock() {
    let start = ContinuousClock.Instant.now
    var watch = CaptureInterruption.StallWatch(frames: 0, at: start)
    let later = start.advanced(by: .milliseconds(900))
    let progressed = watch.observe(frames: 160, at: later)
    // A full timeout after the start, but only 600 ms after the last progress.
    let sinceProgress = watch.observe(frames: 160, at: later.advanced(by: .milliseconds(600)))
    let due = watch.observe(frames: 160, at: later.advanced(by: CaptureInterruption.stallTimeout))
    #expect(!progressed)
    #expect(!sinceProgress)
    #expect(due)
  }

  @Test("the session's failure puts the device's sentence on the pill")
  func interruptedPhaseShowsTheNotice() {
    let interruption = CaptureInterruption(reason: .deviceDisconnected, deviceName: "AirPods Pro")
    let error = MicCaptureError.captureInterrupted(interruption, sentRecording: true)
    let state = PipelinePhase.failed(.audioCaptureFailed(underlying: error)).overlayState
    #expect(state.pillNotice == interruption.pillNotice(sentRecording: true))
    #expect(state.accessibilityLabel == "AirPods Pro disconnected — sent what was recorded.")
    #expect(error.errorDescription == "AirPods Pro disconnected — sent what was recorded.")
  }
}
