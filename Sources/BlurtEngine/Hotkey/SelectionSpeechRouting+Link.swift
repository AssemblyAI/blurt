// A dictation started from outside Blurt (`DictationLink`): no trigger key, so
// no gate, and one entry point that toggles. Apart from the key presses
// (`SelectionSpeechRouting.swift`) only to keep that file readable.
extension SelectionSpeechRouting {
  /// A dictation link opened: start a dictation in the style `id` names (nil
  /// for the main window's selection), or end the one recording. It is a
  /// toggle, as a tapped trigger key is, so a second open of the same link
  /// stops what the first started; Escape still cancels it, as it cancels any
  /// busy session.
  ///
  /// - At rest: press, in that style.
  /// - A recording under way, whatever started it: release it, as its key's
  ///   stop would. A key-started dictation's gate is then synced by the
  ///   terminal phase, as after the recording cap.
  /// - A spoken request recording (an ask, a rewrite…): end it the same way,
  ///   and free the gate its key latched, since no key-up will.
  /// - A read or a job under way: stop it and press, as a dictating key does.
  /// - Anything still deciding, or transcribing: nothing — the link can't tell
  ///   which of the two the user meant to end.
  mutating func toggleDictation(style id: String?) -> [Action] {
    let press = Action.forward(id.map { DictationSession.Command.pressInStyle(id: $0) } ?? .press(key: nil))
    switch mode {
    case .passthrough:
      if sessionCapturing {
        return [.forward(.release)]
      }
      if sessionBusy {
        return []
      }
      // Bringing the mic up from now, not from the phase that follows: a
      // second open before `.connecting` arrives must end this dictation, not
      // send a press the session would refuse. A release sent next queues
      // behind the press; a refused press ends in a terminal phase, which
      // replaces this.
      sessionPhase = .connecting
      return [press]

    case .asking:
      return submit(.release) + [.resetGate]

    case .speaking:
      mode = .passthrough
      sessionPhase = .connecting
      return [.stopSpeech, press]

    case .working:
      mode = .passthrough
      sessionPhase = .connecting
      return [.stopJob, press]

    case .deciding, .selected, .transcribing:
      return []
    }
  }
}
