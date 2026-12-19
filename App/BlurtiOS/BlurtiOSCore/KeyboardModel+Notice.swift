import Foundation

// MARK: - The one line of words under the mic

extension KeyboardModel {
  /// The status line, if any (`VoiceNotice`): what the keyboard knows — Full
  /// Access, the readiness record, the phase on screen, the error it holds,
  /// the press it has out — and what a tap does while the line shows.
  package var statusLine: VoiceNotice.Line? {
    // Read so the timed rows are evaluated again when the clock says so.
    _ = noticeTick
    if localRecording != nil {
      return nil
    }
    if let localError {
      return VoiceNotice.Line(text: localError, tapOpens: .press)
    }
    if canRecordHere {
      return nil
    }
    let line = VoiceNotice.line(
      for: VoiceNotice.Input(
        hasFullAccess: hasFullAccess,
        state: noticeState,
        snapshot: snapshot,
        handshake: handshake.state.notice,
        now: now(),
        heldError: heldError
      )
    )
    #if !DEBUG
      if let line, case .hop = line.tapOpens {
        return VoiceNotice.Line(text: "Open Blurt to continue.", tapOpens: line.tapOpens)
      }
    #endif
    return line
  }

  /// The record the line reads. A preview sets `isListening` by hand with no
  /// record behind it (a preview): the line then reads
  /// the readiness it was given rather than a session that is off.
  private var noticeState: ListeningState? {
    if let listeningState {
      return listeningState
    }
    guard isListening else {
      return nil
    }
    return ListeningState(launchID: UUID(), sequence: 0, window: .open, micLive: true, writtenAt: now())
  }
}

extension PressHandshake.State {
  /// The handshake as the line sees it: the state alone, no payloads.
  package var notice: VoiceNotice.Handshake {
    switch self {
    case .idle:
      .idle

    case .pressing:
      .pressing

    case .owned:
      .owned

    case .stopping:
      .stopping

    case .foreign:
      .foreign

    case .unready(let reason):
      .unready(reason)
    }
  }
}
