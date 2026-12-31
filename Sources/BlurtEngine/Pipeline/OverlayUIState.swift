import Foundation

/// The visual state of the dictation overlay pill. It's a pure projection of
/// `PipelinePhase` — owned here (rather than in the AppKit shell) so the mapping
/// is unit-testable; the shell just renders whatever this resolves to.
public enum OverlayUIState: Equatable, Sendable {
  case idle
  /// The press landed but the mic isn't delivering audio yet (the pipeline's
  /// `.connecting` phase — a Bluetooth route takes ~1–2 s to come up). A steady
  /// state, not a notice: it holds for exactly as long as the hardware takes,
  /// which is a frame or two on the built-in mic. The shell shows a small ring
  /// alone in a circle. The meter is the "speak now" cue, and
  /// speech during the bring-up is unrecoverable, so the pill must not invite it.
  /// The circle expands into the recording waveform once the mic is live.
  case connecting
  case recording
  case processing
  /// Reading the selection (or an answer about it) aloud. Not a pipeline phase:
  /// the app shows a speaker and a meter following the voice while a read plays.
  case speaking
  /// Rewriting the selection (the Rewrite Selection key). Not a pipeline
  /// phase either: the app shows it from the spoken instruction's hand-back
  /// until the rewrite pastes, then the notice a dictation ends with.
  case rewriting
  /// Writing what spoken instructions describe (the Compose From Instructions
  /// key). Not a pipeline phase: the app shows it from the instructions'
  /// hand-back until the writing pastes, then the notice a dictation ends with.
  case composing
  /// Carrying out a spoken command (the Control Your Mac key): planning it,
  /// then its steps. Not a pipeline phase: the app shows it from the
  /// command's hand-back until the last step is done, then `.done` or the error.
  case commanding
  /// The pill shows a brief error in orange. Hover and VoiceOver give the
  /// full message. A structured notice lets the shell shorten a long device
  /// or app name while keeping the diagnosis visible.
  case error(message: String, notice: PillNotice? = nil)
  /// Transcription succeeded and the text was pasted into the focused field. The
  /// shell collapses the pill back to a circle with a success checkmark — the
  /// bookend of the connecting→recording expand — before settling to `.idle`.
  case pasted
  /// Transcription succeeded but nothing editable was focused, so the text was
  /// copied to the clipboard instead of typed. The shell shows this as a brief,
  /// neutral "Copied to clipboard" notice before settling to `.idle`.
  case noTarget
  /// A spoken command was carried out — the command's "Pasted": the pill
  /// collapses to the same success-check circle.
  case done
  /// A complaint about the last command ("that didn't work") was logged
  /// against it rather than planned: a brief "Noted".
  case noted

  /// Seconds a network-bound working state may stay on screen before the pill
  /// reassures the user that the connection is slow rather than frozen.
  public static let slowNetworkThresholdSeconds: Double = 5

  /// The single line the shell measures and displays, or nil for a purely
  /// graphical state. Keep raw diagnostics in help and VoiceOver so a server
  /// response or filename never appears over another app.
  public var pillText: String? {
    switch self {
    case .processing:
      "Processing…"

    case .rewriting:
      "Rewriting…"

    case .composing:
      "Writing…"

    case .commanding:
      "Running command…"

    case .noTarget:
      "Copied to clipboard"

    case .noted:
      "Feedback noted"

    case .error(_, let notice?):
      notice.text

    case .error(let message, nil):
      if message.hasPrefix("Transcription failed:") {
        "Couldn’t transcribe audio"
      } else if message.hasPrefix("Audio capture failed:") {
        "Couldn’t record audio"
      } else if message == "No microphone is available." {
        "No microphone available"
      } else {
        "Couldn’t complete request"
      }

    case .idle, .connecting, .recording, .speaking, .pasted, .done:
      nil
    }
  }

  /// Copy shown once a network-bound working state passes
  /// `slowNetworkThresholdSeconds` on a poor connection, or nil for local/final
  /// states that never wait on a remote reply.
  public var slowPillText: String? {
    switch self {
    case .processing:
      "Slow connection…"

    case .rewriting:
      "Still rewriting…"

    case .composing:
      "Still writing…"

    case .commanding:
      "Still working…"

    case .idle, .connecting, .recording, .speaking, .error, .pasted, .noTarget, .done, .noted:
      nil
    }
  }

  /// The VoiceOver label for the pill in this state. Owned here (not in the
  /// AppKit shell) so the wording is in one place: the shell reads it both as the
  /// pill's accessibility label and as the spoken announcement for the transient
  /// notices below, which would otherwise restate the same strings.
  public var accessibilityLabel: String {
    switch self {
    case .idle:
      "Blurt."

    case .connecting:
      "Connecting to the microphone."

    case .recording:
      "Recording."

    case .speaking:
      "Reading aloud."

    case .rewriting:
      "Rewriting the selection."

    case .composing:
      "Writing your message."

    case .commanding:
      "Carrying out your command."

    case .processing:
      "Processing."

    case .error(let message, _):
      message

    case .pasted:
      "Your dictation was pasted."

    case .noTarget:
      "Blurt couldn’t paste here. Your text is on the clipboard."

    case .done:
      "Command complete."

    case .noted:
      "Blurt marked the last command as unsuccessful."
    }
  }

  /// How long the shell should hold this transient notice on the pill before
  /// auto-reverting to `.idle` (announcing it for VoiceOver first, since the
  /// non-activating pill never takes focus), or `nil` for a steady state held
  /// for as long as the pipeline is in it. A failed or "copied" notice lingers
  /// long enough to read; a successful "Pasted" needs far less, so it clears
  /// faster and the interaction feels snappier. Owned here so the dwell policy
  /// is unit-tested and a new notice can't ship without one.
  public var noticeDwellSeconds: Double? {
    switch self {
    // Allow time for the pill to collapse and the checkmark to register.
    case .pasted, .done:
      1.0

    case .noted:
      0.8

    // A sentence, not a word: long enough to read the device name.
    case .error(_, _?):
      3.0

    case .error, .noTarget:
      1.6

    case .idle, .connecting, .recording, .processing, .speaking, .rewriting, .composing, .commanding:
      nil
    }
  }

  /// The words written on the pill for a failure that spells out its reason, or
  /// nil for the states the pill shows as a status word or meter. The sentence
  /// form is `accessibilityLabel`.
  public var pillNotice: PillNotice? {
    guard case .error(_, let notice) = self else {
      return nil
    }
    return notice
  }
}

extension PipelinePhase {
  /// How this phase should be presented on the overlay pill.
  public var overlayState: OverlayUIState {
    switch self {
    // `.handedBack` hides the pill: the transcript went to the host (an ask
    // about the selection, answered aloud), so there is nothing to confirm.
    case .idle, .cancelled, .handedBack:
      .idle

    // `.injecting` maps to `.processing`, NOT `.idle`. The shell reads an `.idle`
    // projection as "dismiss the pill", so mapping this working phase to idle
    // started a fade-out mid-dictation: two wasted animation groups on the fast
    // path, and on the slow one (the injector's activation wait runs up to 350 ms)
    // the fade completed, ordering the panel out and tearing down the pill's
    // content — then `.pasted` arrived and faded it back in. A visible blink at
    // the end of a dictation, worst when the user has switched apps mid-transcribe.
    case .injecting:
      .processing

    // Its own pill state, NOT `.recording`: the phase exists precisely because
    // capture hasn't begun, so projecting it onto the recording pill would put
    // the microphone icon and a live meter on screen over a mic that isn't
    // delivering yet — the "speak now" cue the whole gate exists to withhold.
    case .connecting:
      .connecting

    case .recording:
      .recording

    case .transcribing:
      .processing

    // A setup blocker (a missing API key or permission) is an expected state,
    // not a fault: the shell routes it to the settings window — the actionable
    // fix — so the pill stays calm idle rather than flashing red on the way. The
    // classification is `PipelinePhase.setupBlocker`, so this and the shell's
    // navigation can't disagree about which failures are setup states.
    case .failed(let error) where error.isSetupBlocker:
      .idle

    case .failed(.sttFailed(let cause)):
      if let failure = NetworkFailure.classify(cause) {
        .error(message: cause.localizedDescription, notice: failure.pillNotice)
      } else {
        .error(message: BlurtError.sttFailed(underlying: cause).errorDescription ?? "Dictation failed.")
      }

    case .failed(let error):
      // A capture fault with its own pill notice (the silent mic) speaks in its
      // own sentence, not the "Audio capture failed: …" wrapper.
      if case .audioCaptureFailed(let underlying as MicCaptureError) = error, let notice = underlying.pillNotice {
        .error(message: underlying.errorDescription ?? notice.text, notice: notice)
      } else {
        .error(message: error.errorDescription ?? "Dictation failed.")
      }

    case .pasted:
      .pasted

    case .noTarget:
      .noTarget
    }
  }
}

extension PipelinePhase {
  /// The pill once a read ends, this being the session's last phase. A steady
  /// state still under way (a capture, a transcription) shows again; a notice
  /// (Pasted, Copied, an error) belonged to a dictation that ended before the
  /// read did, so the pill settles to idle rather than replaying it — and
  /// VoiceOver re-announcing it.
  public var overlayStateAfterSpeech: OverlayUIState {
    overlayState.noticeDwellSeconds == nil ? overlayState : .idle
  }

  /// The pill for this phase while a read may be playing, or nil to leave the
  /// pill as it is. A read wears the pill until it ends (`.speaking`); only a
  /// new capture takes it over — a press stops the read first — so an earlier
  /// dictation finishing mid-read can neither cover nor hide it.
  ///
  /// `processingAs`: what this phase's transcription shows as when it's a
  /// job's spoken words rather than a dictation — `.rewriting` for a Rewrite
  /// Selection press's instruction, `.composing` for a compose press's,
  /// `.commanding` for a command — so the pill
  /// reads as one step from release to the job's end.
  public func overlayState(whileSpeaking speaking: Bool, processingAs: OverlayUIState? = nil) -> OverlayUIState? {
    if speaking, !isCapturing {
      return nil
    }
    // A rewrite's or a command's words handed back: the router shows its own
    // state ("Rewriting", "Working") the moment it takes them, so hiding the
    // pill here only made it blink — and, mid-fade, vanish (2026-11-04).
    if case .handedBack = self, processingAs != nil {
      return nil
    }
    return overlayState == .processing ? processingAs ?? overlayState : overlayState
  }
}
