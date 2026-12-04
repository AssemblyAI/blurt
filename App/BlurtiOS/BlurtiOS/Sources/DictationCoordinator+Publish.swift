import BlurtEngine
import BlurtiOSCore

// MARK: - The phase, written for the keyboard
//
// What the keyboard reads: the phase with the press it answers and the
// dictation it names, written to the App Group and signalled.

extension DictationCoordinator {
  /// What the keyboard hears for a setup blocker: the Mac shows one as calm idle
  /// beside a settings button, but the keyboard has no such button, so it gets
  /// an error naming the fix. The missing key is the blocker this app meets
  /// today; a denied microphone gets its own line rather than reading as
  /// "needs an API key", should a capture path ever raise it here.
  static func setupNotice(for blocker: BlurtError) -> (message: String, reason: FailureReason) {
    switch blocker {
    case .microphonePermissionMissing:
      ("Blurt needs the microphone. Allow it in Settings.", .micDenied)

    // Missing or refused, the key is entered in the app, so both say to open it.
    case .apiKeyRejected:
      ("AssemblyAI didn't accept your API key. Open Blurt to check it.", .noKey)

    default:
      ("Blurt needs an API key. Open Blurt to add one.", .noKey)
    }
  }

  /// Why the phase is an error, typed, for the keyboard's line: a capture
  /// failure's reason; nothing for a failure the engine words itself.
  func reason(for phase: PipelinePhase) -> FailureReason? {
    guard case .failed(.audioCaptureFailed(let underlying)) = phase else {
      return nil
    }
    return CaptureFailure.reason(for: underlying)
  }

  func publish(_ state: OverlayUIState, reason: FailureReason? = nil) {
    let snapshot = PhaseSnapshot(
      state: PhaseSnapshot.State(state),
      message: PhaseSnapshot.message(for: state),
      level: Double(level),
      at: now(),
      command: lastCommandID,
      reason: reason,
      answers: answers,
      dictation: inFlight,
      launchID: window.launchID,
      recordingSince: recordingSince
    )
    store.write(snapshot, forKey: BlurtShared.Key.phase)
    store.post(BlurtShared.Signal.phase)
  }
}
