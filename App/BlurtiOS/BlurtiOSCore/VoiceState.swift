import BlurtEngine

/// What the voice control shows, from what the app published: one struct the
/// keyboard's key and the app's hero both draw from, so the two never tell a
/// different story. The keyboard builds it from the App Group's phase
/// snapshot, the app from the engine's overlay state; every visual decision
/// — the ring, a glyph, dimming, whether the meter is up — is a property here
/// and tested, not a branch in a view.
package nonisolated struct VoiceState: Equatable {
  /// The same states the keyboard reads from the App Group, so the keyboard's
  /// and the app's phases can't drift apart.
  package typealias Phase = PhaseSnapshot.State

  package enum Ring: Equatable {
    /// At rest, or while recording (the meter says it all).
    case still
    /// The mic coming up, the words being made.
    case sweeping
    /// A notice: green for the words landing, orange for a failure.
    case solid(Tone)
  }

  package enum Tone: Equatable {
    case ok
    case error
  }

  package enum Glyph: Equatable {
    case clipboard
    case exclamation
  }

  package let phase: Phase
  /// Whether a press can do anything but open the app: Full Access and the
  /// app listening (the keyboard), the mic window open (the app).
  package let isReady: Bool
  /// The voice level while recording, 0…1.
  package let level: Float
  /// The error's own words, for VoiceOver.
  package let message: String?

  /// The meter is up and is the key.
  package var isRecording: Bool { isReady && phase == .recording }

  /// Something is in flight: the mic coming up, the voice, the words being made.
  package var isWorking: Bool { isReady && !isSettled }

  package var isNotice: Bool { isSettled && phase != .idle }

  /// Nothing in flight — the moments the cancel control has nothing to cancel.
  package var isSettled: Bool { phase.isSettled }

  /// Something is in flight and Blurt is there to stop it: no × beside a
  /// dimmed mic whose app is gone.
  package var canCancel: Bool { !isSettled && isReady }

  package var ring: Ring {
    switch phase {
    case .error:
      return .solid(.error)

    case .pasted, .copied:
      return .solid(.ok)

    case .connecting, .processing:
      return isReady ? .sweeping : .still

    case .idle, .recording:
      return .still
    }
  }

  /// Only the two notices that need saying carry a glyph. The exclamation
  /// shows whether or not Blurt is ready: a failure often is why it isn't
  /// (the mic taken, the window closed under the dictation), and the line
  /// beneath the dimmed key says which.
  package var glyph: Glyph? {
    switch phase {
    case .copied:
      return isReady ? .clipboard : nil

    case .error:
      return .exclamation

    case .idle, .connecting, .recording, .processing, .pasted:
      return nil
    }
  }

  /// The key turns green only when a tap can start or finish dictation.
  package var dimmed: Bool { !isReady || (isWorking && !isRecording) }

  package var buttonTitle: String {
    if !isReady {
      return "Open Blurt"
    }
    return isRecording ? "Finish" : "Start"
  }

  package var accessibilityLabel: String {
    isReady ? "\(buttonTitle) dictation" : buttonTitle
  }

  /// The same progress message is visible in the bar and spoken by the mic.
  package var activity: String? {
    guard isReady else {
      return nil
    }
    switch phase {
    case .connecting:
      return "Starting…"

    case .recording:
      return "Listening…"

    case .processing:
      return "Transcribing…"

    case .idle, .copied, .pasted, .error:
      return nil
    }
  }

  package var accessibilityValue: String {
    phase == .error ? message ?? "Dictation failed." : activity ?? ""
  }

  package init(phase: Phase, isReady: Bool, level: Float = 0, message: String? = nil) {
    self.phase = phase
    self.isReady = isReady
    self.level = level
    self.message = message
  }

  /// The keyboard's: from the phase the app published.
  package init(snapshot: PhaseSnapshot, isReady: Bool) {
    self.init(phase: snapshot.state, isReady: isReady, level: Float(snapshot.level), message: snapshot.message)
  }

  /// The app's: from the engine's overlay state, mapped as the app publishes
  /// it to the keyboard.
  package init(overlay: OverlayUIState, windowOpen: Bool, level: Float) {
    let mapped = Phase(overlay)
    self.init(
      phase: mapped,
      isReady: windowOpen,
      level: mapped == .recording ? level : 0,
      message: PhaseSnapshot.message(for: overlay)
    )
  }
}

extension PhaseSnapshot.State {
  /// Nothing in flight: a notice, or rest.
  nonisolated package var isSettled: Bool {
    switch self {
    case .idle, .pasted, .copied, .error:
      true

    case .connecting, .recording, .processing:
      false
    }
  }

  /// The engine's overlay state as the orb shows it. "No target" is the words
  /// going to the clipboard — the keyboard's "copied" — and a silent mic is an
  /// error like any other: the iPhone has no wide pill for its notice.
  nonisolated package init(_ overlay: OverlayUIState) {
    self =
      switch overlay {
      // Reading aloud, rewriting, composing and commands are the Mac's alone, so the iPhone never sees them.
      case .idle, .speaking, .rewriting, .composing, .commanding, .done, .noted:
        .idle

      case .connecting:
        .connecting

      case .recording:
        .recording

      case .processing:
        .processing

      case .pasted:
        .pasted

      case .noTarget:
        .copied

      case .error:
        .error
      }
  }
}

extension PhaseSnapshot {
  /// The words an overlay state carries for VoiceOver: an error's own (the
  /// silent mic's sentence, with the device name, included).
  nonisolated package static func message(for overlay: OverlayUIState) -> String? {
    switch overlay {
    case .error(let message, _):
      message

    case .idle, .connecting, .recording, .processing, .speaking, .rewriting, .composing, .commanding, .pasted,
      .noTarget, .done, .noted:
      nil
    }
  }
}
