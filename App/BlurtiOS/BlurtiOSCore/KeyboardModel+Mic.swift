// MARK: - The mic key: tap to start or finish

extension KeyboardModel {
  /// Whether a tap on the orb can do anything but open the app.
  package var isReady: Bool { hasFullAccess && isListening }

  /// Why a press would not record now, as the record says it; `sessionOff`
  /// with no record, or with no Full Access to read one.
  package var readinessReason: FailureReason? {
    guard hasFullAccess else {
      return .sessionOff
    }
    guard !isListening else {
      return nil
    }
    return listeningState?.notReady(now: now()) ?? .sessionOff
  }

  /// The button and the press use the same route even when a suggestion
  /// occupies the space that would otherwise explain the next action.
  private var micReadiness: (ready: Bool, reason: FailureReason?) {
    switch statusLine?.tapOpens {
    case .hop(let reason):
      (false, reason ?? readinessReason)

    case .setup:
      (false, .sessionOff)

    case .press, .buzz, nil:
      (isReady, readinessReason)
    }
  }

  /// What the voice control shows: the phase the app published — or, from
  /// the press going out until the app answers it, the mic coming up.
  package var voiceState: VoiceState {
    if let localRecording {
      return VoiceState(phase: localRecording.phase, isReady: true, level: localRecording.level)
    }
    if canRecordHere {
      return VoiceState(phase: .idle, isReady: true)
    }
    if showsConnecting, snapshot.state.isSettled {
      return VoiceState(phase: .connecting, isReady: isReady)
    }
    return VoiceState(snapshot: snapshot, isReady: micReadiness.ready)
  }

  /// The keyboard button, VoiceOver, hands-free and the status line all
  /// take the same route. Read readiness again at the moment of the tap.
  package func tapMic() {
    resetEditing()
    stylePickerOpen = false
    readListeningState()
    setLocalError(nil)
    if handleLocalPress() {
      return
    }
    let (ready, reason) = micReadiness
    heldError = nil
    KeyboardLog.readiness(sequence: listeningState?.sequence, ready: ready, reason: reason)
    let event = PressHandshake.Event.micTapped(
      ready: ready, reason: reason, phase: snapshot.state, inFlight: snapshot.dictation
    )
    perform(handshake.handle(event, now: now()))
  }

  /// The × key: the dictation ends and its words are thrown away.
  package func cancel() {
    if localRecording != nil {
      cancelLocalRecording()
      return
    }
    let processing = snapshot.state == .processing ? snapshot.dictation?.id : nil
    perform(handshake.handle(.cancelTapped(processing: processing), now: now()))
  }

  /// A swipe that began on the orb (the panel's carousel) after its press
  /// went out: undo exactly what that press did, while nothing has been
  /// recorded — the press unanswered, or its dictation still coming up. Over
  /// a recording or words being made the swipe undoes nothing: the press
  /// latched onto it at most, and a cancel would land on the words — the
  /// picture can say recording for a moment after this keyboard released
  /// it, and a press the orb ignored started nothing.
  package func undoPress() {
    switch snapshot.state {
    case .recording, .processing:
      return

    case .idle, .connecting, .pasted, .copied, .error:
      perform(handshake.undoBeforeRecording(now: now()))
    }
  }
}
