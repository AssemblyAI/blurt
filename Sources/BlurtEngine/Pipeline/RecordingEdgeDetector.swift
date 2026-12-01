/// Edge-detector over `PipelinePhase.recording`, for hosts that must act when a
/// recording starts and undo it when the recording stops — the record chimes
/// (`CueSoundPlayer`) and the media pause/resume (`MediaPauseGate`), which want
/// the identical edges and had no business each re-deriving them.
///
/// The host calls `edge(for:)` on *every* pipeline phase, so this reports
/// `.began` only on the not-recording→recording transition and `.ended` only on
/// the recording→not-recording one, staying silent while a phase repeats and
/// across transitions between two non-recording phases (`.transcribing` →
/// `.pasted`, say). Value type holding a single edge bit; the host owns one
/// instance for the app's lifetime.
///
/// The edge is `.recording` specifically, **not** "a press happened". In
/// production the press first claims `.connecting` while `MicCapture`'s liveness
/// gate waits for the input route to deliver frames, so `.began` rides the
/// connecting→recording edge by construction — the start chime sounds when audio
/// is actually flowing, not when the key went down. That ordering is the point:
/// the chime is a "speak now" cue, and on a Bluetooth route the two moments are
/// ~1–2 s apart, during which nothing is captured. Chiming at the press invites
/// the user to speak into a dead mic and loses the first words of the utterance.
///
/// Note `.ended` fires when the *mic* stops, not when the dictation reaches a
/// terminal phase — the transcribe/inject tail is no longer recording, so
/// anything suppressed for the microphone's benefit should be restored there
/// rather than a second or two later.
public struct RecordingEdgeDetector: Sendable {
  private var wasRecording = false

  /// Whether the last phase seen was `.recording`: the mic is open.
  var isRecording: Bool { wasRecording }

  public init() {
    // Nothing to set up: a fresh detector has not seen a recording.
  }

  /// The edge `phase` crossed, or `nil` when the recording state didn't move.
  public mutating func edge(for phase: PipelinePhase) -> RecordingEdge? {
    let nowRecording = phase == .recording
    defer { wasRecording = nowRecording }
    switch (wasRecording, nowRecording) {
    case (false, true):
      return .began

    case (true, false):
      return .ended

    default:
      return nil
    }
  }
}
