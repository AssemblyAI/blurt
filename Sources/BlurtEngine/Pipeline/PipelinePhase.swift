import Foundation

public enum PipelinePhase: Equatable, Sendable {
  case idle
  /// The press was accepted and the mic is being brought up: `MicCapture`'s
  /// liveness gate is still waiting for the input route to deliver frames (a
  /// Bluetooth profile switch takes ~1–2 s). Claimed *before* `mic.start()`, so
  /// the overlay answers the keypress immediately instead of at whatever moment
  /// the hardware finishes coming up.
  ///
  /// Deliberately distinct from `.recording` rather than folded into it. The
  /// projections below present it as a warming-up state, never as live capture,
  /// and the start chime waits for `.recording` — so **the user is never cued to
  /// speak into a mic that isn't delivering yet**, which is how the first words
  /// of an utterance went missing on AirPods. Non-terminal, so a second press
  /// during it is refused like one during `.recording`.
  case connecting
  case recording
  case transcribing
  case injecting
  case failed(BlurtError)
  case cancelled
  /// Transcription succeeded and the text was pasted into the focused field. A
  /// terminal, non-error outcome — the overlay shows a quiet "pasted" notice as
  /// the mirror of `.noTarget`'s "copied" notice before settling back to idle.
  case pasted
  /// Transcription succeeded but the paste had nowhere to land — no editable
  /// field was focused, or the target app quit/refused activation — so the text
  /// was left on the clipboard. A terminal, non-error outcome — the overlay
  /// shows a quiet "copied" notice rather than the red failure flash.
  case noTarget
  /// Transcription succeeded and the press asked for the text back instead of a
  /// paste (`DictationSession.Command.pressHandingBack`, read-aloud's "ask about
  /// the selection"). Carries the transcript, as the service returned it and
  /// before text shortcuts expand it. A terminal, non-error outcome that the pill
  /// renders as idle: what happens next is the host's.
  ///
  /// A phase rather than a callback so the host reads the transcript and the end
  /// of the dictation from one ordered stream. Two streams can deliver in either
  /// order, and a router that saw "it ended" first would drop the transcript.
  case handedBack(String)

  /// Whether the dictation has finished (or never started) — nothing in flight.
  ///
  /// Exhaustive (no `default:`) so adding a phase is a compile error here rather
  /// than a silent "not terminal" — the same reason `menuBarStatus` lists every
  /// case. A phase wrongly reading as non-terminal strands the trigger's gate,
  /// swallowing the user's next press.
  public var isTerminal: Bool {
    switch self {
    case .idle, .failed, .cancelled, .pasted, .noTarget, .handedBack:
      true

    case .connecting, .recording, .transcribing, .injecting:
      false
    }
  }

  /// Whether audio capture is in progress or being brought up — `.connecting`
  /// (the mic is opening, nothing recorded yet) or `.recording`. The window the
  /// style switch is locked for: a style clicked mid-utterance would make the
  /// request's instruction disagree with what the switcher showed at press time.
  /// Exhaustive for the same reason as `isTerminal`.
  public var isCapturing: Bool {
    switch self {
    case .connecting, .recording:
      true

    case .idle, .transcribing, .injecting, .failed, .cancelled, .pasted, .noTarget, .handedBack:
      false
    }
  }

  /// The blocker behind this phase when it represents an unfinished **setup**
  /// step rather than a fault — something the user must go and fix, not a
  /// dictation that broke. Nil for every other phase and every genuine failure.
  ///
  /// Owned here so the classification exists once. Two consumers act on it and
  /// they must agree: `overlayState` renders it as calm `.idle` (no red flash on
  /// the way to the fix), and the host routes it to whatever surfaces setup. When
  /// both re-derived it by pattern-matching `.failed(.apiKeyMissing)`, adding a
  /// second blocker — the missing microphone and Accessibility grants are the
  /// ones that followed — meant remembering both sites, and missing either gives
  /// a red flash with no route to the fix, or a press that silently does nothing.
  public var setupBlocker: BlurtError? {
    guard case .failed(let error) = self, error.isSetupBlocker else {
      return nil
    }
    return error
  }
}

extension BlurtError {
  /// True for errors that mean "setup isn't finished" rather than "dictation
  /// failed". Internal: hosts ask `PipelinePhase.setupBlocker`, which is the form
  /// they actually need.
  ///
  /// Exhaustive for the same reason as `PipelinePhase.isTerminal`: a new error
  /// that *is* a setup step must not default to "genuine failure", which shows a
  /// red flash with no route to the fix.
  ///
  /// The two permissions count alongside the key: each is a grant only the user
  /// can give, and the host's setup surface already shows the fix for it. The
  /// microphone's is raised at press (the host's readiness check) or by the
  /// capture build itself; Accessibility's by the injector at paste time.
  var isSetupBlocker: Bool {
    switch self {
    case .apiKeyMissing, .apiKeyRejected, .microphonePermissionMissing, .accessibilityPermissionMissing:
      true

    case .sttFailed, .targetAppLost, .audioCaptureFailed, .noEditableTarget:
      false
    }
  }
}

extension BlurtError: Equatable {
  public static func == (lhs: BlurtError, rhs: BlurtError) -> Bool {
    switch (lhs, rhs) {
    case (.accessibilityPermissionMissing, .accessibilityPermissionMissing),
      (.microphonePermissionMissing, .microphonePermissionMissing),
      (.apiKeyMissing, .apiKeyMissing),
      (.apiKeyRejected, .apiKeyRejected),
      (.targetAppLost, .targetAppLost),
      (.noEditableTarget, .noEditableTarget):
      return true

    case let (.sttFailed(lhsUnderlying), .sttFailed(rhsUnderlying)),
      let (.audioCaptureFailed(lhsUnderlying), .audioCaptureFailed(rhsUnderlying)):
      // Compare wrapped errors by their bridged NSError identity (domain + code)
      // rather than `localizedDescription`. The description is human-facing copy:
      // comparing it would make equality silently depend on message wording, so a
      // localization or phrasing tweak could break a test. Domain + code is the
      // stable identity of the underlying error. Payloads are ignored too —
      // `inputNeverDelivered` on two different devices compares equal — so don't
      // dedupe phases on `==` where the device name matters; the overlay compares
      // `OverlayUIState`, which carries it.
      let lhsError = lhsUnderlying as NSError
      let rhsError = rhsUnderlying as NSError
      return lhsError.domain == rhsError.domain && lhsError.code == rhsError.code

    default:
      return false
    }
  }
}
