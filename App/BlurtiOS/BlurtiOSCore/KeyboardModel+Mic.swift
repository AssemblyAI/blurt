import BlurtEngine

// MARK: - The mic key: the handshake, driven by the finger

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

  /// Finger down on the mic key: the signal. The readiness record is read now
  /// — not a beat ago — and the status line's own routing comes first: a line
  /// that says the tap opens Blurt makes it so, whatever the record says, so
  /// the words and the tap can never disagree. Then the handshake decides: a
  /// press, a stop of the dictation running, a buzz over words being made.
  package func micDown() {
    suggestions.reset()
    // The style row closes as the finger lands: the bar is the dictation's now.
    stylePickerOpen = false
    readListeningState()
    setLocalError(nil)
    if handleLocalPress() {
      return
    }
    let (ready, reason) = micReadiness
    heldError = nil
    touchDown = elapsed
    KeyboardLog.readiness(sequence: listeningState?.sequence, ready: ready, reason: reason)
    let event = PressHandshake.Event.micDown(
      ready: ready, reason: reason, phase: snapshot.state, inFlight: snapshot.dictation
    )
    perform(handshake.handle(event, now: now()))
  }

  /// Finger up. The gate is told, so it stays in step; the handshake gets
  /// how long the finger was down: a hold's lift is the stop, sent at once;
  /// a tap's lift sends nothing; a refused press hops.
  package func micUp() { lift(isTap: false) }

  /// The lift itself. `isTap` lifts at the touch's own stamp, held for no
  /// time at all: a tap is a tap however long `micDown` took to run.
  private func lift(isTap: Bool) {
    if let start = localTouch {
      localTouch = nil
      if !isTap, elapsed - start >= .seconds(handshake.holdThreshold) { localRecording?.finish() }
      return
    }
    let liftAt = isTap ? touchDown ?? elapsed : elapsed
    let held = touchDown.map { liftAt - $0 } ?? .zero
    _ = gate.modifierUp(at: liftAt)
    touchDown = nil
    perform(handshake.handle(.micUp(heldFor: held / .seconds(1)), now: now()))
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

  /// A tap: finger down and up at once. Hands-free presses this way, and so
  /// does a tap on the status line — the line says what the tap does, and
  /// `micDown` routes it exactly as it would a tap on the mic.
  ///
  /// The lift is not timed from the clock: finger down writes the press, and
  /// on a busy device (or under a sanitizer) that alone can outlast
  /// `holdThreshold`, which would turn the tap into a hold whose lift stops
  /// the dictation it just started.
  package func tapMic() {
    micDown()
    lift(isTap: true)
  }
}
