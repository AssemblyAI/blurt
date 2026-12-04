/// A live capture that ended without anyone asking it to: the input device
/// vanished (AirPods ran flat or moved to another device, an interface was
/// unplugged, a Continuity mic went out of range) after the liveness gate had
/// already confirmed it.
///
/// The bring-up has `MicLiveness` for this; the steady state used to have
/// nothing, so the pill stayed on `● REC` over a flat meter while the user kept
/// talking, and key-up sent only the audio from before the drop. A capture that
/// reports one of these is released — the words captured so far are already
/// streamed and worth having — and the dictation ends with a notice naming the
/// device (`MicCaptureError.captureInterrupted`). Nothing re-attaches to another
/// device mid-utterance: that is the long-lived-graph trap the fresh
/// per-capture session exists to avoid.
///
/// Pure — the wording and the stall rule are unit-tested here, away from the
/// hardware-bound recorder that detects them.
public struct CaptureInterruption: Equatable, Sendable {
  /// What the recorder saw. Three signals, one outcome: they differ only in
  /// what a field report needs to tell apart.
  public enum Reason: Equatable, Sendable {
    /// `AVCaptureDevice.wasDisconnectedNotification` for the session's device.
    case deviceDisconnected
    /// `AVCaptureSession.runtimeErrorNotification`, with the `AVError` code
    /// when the notification carried one.
    case sessionError(code: Int?)
    /// The session stayed up but stopped delivering frames for
    /// `stallTimeout` — the case neither notification covers.
    case framesStalled
  }

  /// Watches the delivered-frame count for the stall that `framesStalled`
  /// reports. A running `AVCaptureSession` delivers buffers continuously —
  /// silence included, as zero-valued frames — so a count that stops moving for
  /// `stallTimeout` means the device stopped, never that the user went quiet.
  struct StallWatch: Equatable, Sendable {
    private var frames: Int
    private var since: ContinuousClock.Instant

    init(frames: Int, at instant: ContinuousClock.Instant) {
      self.frames = frames
      since = instant
    }

    /// Records a reading of the frame count and answers whether it has now
    /// stood still for at least `stallTimeout`.
    mutating func observe(frames current: Int, at instant: ContinuousClock.Instant) -> Bool {
      guard current == frames else {
        frames = current
        since = instant
        return false
      }
      return since.duration(to: instant) >= CaptureInterruption.stallTimeout
    }
  }

  /// How long the frame count may stand still before the capture counts as
  /// ended. Frames arrive every ~10–20 ms on every transport measured, so a
  /// second is ~50 missed buffers: far past any scheduling hiccup, and short
  /// enough that the user has not talked long into a dead mic.
  static let stallTimeout: Duration = .seconds(1)

  /// How often the recorder reads the frame count for `StallWatch`.
  static let watchdogInterval: Duration = .milliseconds(250)

  public let reason: Reason
  /// The device's name as the session opened it, or nil when it had none to
  /// read (the system default could not be resolved).
  public let deviceName: String?

  public init(reason: Reason, deviceName: String?) {
    self.reason = reason
    self.deviceName = deviceName
  }

  /// The pill's words for this interruption. `sentRecording` says whether what
  /// was captured before it went on to be transcribed — true once a transcript
  /// came back, false when there was too little audio or nothing was heard.
  func pillNotice(sentRecording: Bool) -> PillNotice {
    let what =
      switch reason {
      case .deviceDisconnected:
        "disconnected"

      case .sessionError, .framesStalled:
        "stopped sending audio"
      }
    return PillNotice(
      subject: deviceName ?? "The microphone",
      predicate: sentRecording ? "\(what) — sent what was recorded" : what
    )
  }

  /// The one line `MicCapture` logs when a live capture ends on its own, in
  /// `MicLiveness.logSummary`'s style so a field report can tell "the device
  /// vanished" from "the user released": the reason, the device, how much had
  /// been captured, and the raw CoreAudio transport.
  func logSummary(deliveredFrames: Int, transportType: UInt32?) -> String {
    let cause =
      switch reason {
      case .deviceDisconnected:
        "device disconnected"

      case .sessionError(let code):
        "session runtime error \(code.map { "\($0)" } ?? "nil")"

      case .framesStalled:
        "no frames for \(Int(Self.stallTimeout.milliseconds.rounded())) ms"
      }
    let transport = transportType.map { "\($0)" } ?? "nil"
    let device = deviceName ?? "unknown"
    return "capture interrupted: \(cause), device=\(device) frames=\(deliveredFrames) transport=\(transport)"
  }
}
