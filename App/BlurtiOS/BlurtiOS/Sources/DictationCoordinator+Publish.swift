import BlurtEngine
import BlurtiOSCore
import Foundation

// MARK: - The phase, written for the keyboard
//
// What the keyboard reads: the phase with the press it answers and the
// dictation it names, written to the App Group and signalled.

extension DictationCoordinator {
  /// What the keyboard hears for a setup blocker: the Mac shows one as calm idle
  /// beside a settings button, but the keyboard has no such button, so it gets
  /// an error naming the fix. The keyboard shows `reason`'s line when there is
  /// one (and a tap on it opens the app), else `message`.
  ///
  /// Exhaustive, with no `default`, for the reason `BlurtError.isSetupBlocker`
  /// is: a blocker the engine adds must get a deliberate line here, not fall
  /// through to a neighbour's ("needs an API key" for a missing Accessibility
  /// grant, as an `if` chain once did).
  static func setupNotice(for blocker: BlurtError) -> (message: String, reason: FailureReason?) {
    switch blocker {
    case .microphonePermissionMissing:
      ("Blurt needs the microphone. Allow it in Settings.", .micDenied)

    // Missing or refused, the key is entered in the app, so both say to open it.
    case .apiKeyMissing:
      ("Blurt needs an API key. Open Blurt to add one.", .noKey)

    case .apiKeyRejected:
      ("AssemblyAI didn't accept your API key. Open Blurt to check it.", .noKey)

    // The iPhone pastes through the keyboard, never Accessibility, so no step
    // in the app fixes this: the words, and no hop to the app.
    case .accessibilityPermissionMissing:
      ("Blurt couldn't insert the words here.", nil)

    // Not setup blockers: `setupNotice` is only called with
    // `phase.setupBlocker`, so these never reach it. The engine's own words,
    // should one ever do.
    case .sttFailed, .targetAppLost, .audioCaptureFailed, .noEditableTarget:
      (blocker.localizedDescription, nil)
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
    #if DEBUG
      DictationActivity(phase, listening: window.state?.window == .open).report()
    #endif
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
