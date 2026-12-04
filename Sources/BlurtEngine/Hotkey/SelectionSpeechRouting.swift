/// Decides what each trigger command does, by the action of the key that
/// pressed (`TriggerKeyAction`): a dictating key's commands go straight to the
/// dictation session; a read-aloud key reads the selection aloud; an ask key
/// records a spoken request about the selection and reads the answer; a rewrite
/// key records a spoken instruction and pastes the selection, rewritten, over
/// it; a compose key records spoken instructions and pastes what they
/// describe at the cursor; a command key records a spoken command and
/// carries it out. It is a
/// pure state machine. The app's `SelectionSpeechRouter` carries out the
/// actions it returns (the AX read, the hold timer, the speech task, the gate
/// resets), the same split as `DictationKeyRouter` under `DictationKeyTap`.
///
/// **A dictating key never waits on the selection.** Only a read or ask press
/// reads it, so dictation's recording starts at the press as it always has.
///
/// **Read, ask and rewrite follow their key's tap/hold mode, like dictation**, with one
/// difference: nothing starts at the key-down. A modifier going down over a
/// selection is as often the start of ⌘C as a request to hear it, so the read
/// (or the mic, for an ask) waits for the press to prove itself: a tap (the
/// gate's `.latch`), or the key still down `holdDelay` later in a mode that
/// holds. A combo or a click before then (`.cancel`) did nothing. After that:
/// - A tap's read frees the gate and plays until it ends or any key is
///   pressed: the dictation key then dictates. A hold's plays until the key is
///   let go.
/// - A tapped ask records until the next tap, as a dictation does; a held ask
///   until the key is let go. Then the transcript comes back as `.handedBack`
///   and the answer is read. A rewrite records the same way, and its
///   transcript is the instruction the selection is rewritten by.
/// - A command records the same way, and its transcript is carried out. It
///   needs no selection, so it skips the read: the press is `.selected` from
///   the key-down, and still waits to prove itself before the mic opens. A
///   compose press does the same, and its transcript is the instructions for
///   what to write.
///
/// The Accessibility read is in flight while those signals land, so a press
/// first waits in `.deciding`, noting them, and acts once the read returns.
/// With nothing selected the press does nothing.
///
/// **This owns every "the gate is stale" decision.** A dictation that ends
/// without a key event leaves the gate latched, and so does a read that ends on
/// its own, or a held ask let go before its read returns. Each asks for a
/// different reset: `.syncGateAfterSession` goes through the tap's recovery path,
/// for a dictation, while `.resetGate` just clears it, because no recording is
/// involved.
struct SelectionSpeechRouting: Sendable {
  // Internal, not private, only so the endings (`SelectionSpeechRouting+Endings`)
  // can reach them from their own file.
  var mode = Mode.passthrough
  /// The session's last phase, as its stream reported it — or as a link's
  /// press set it ahead of that (`toggleDictation`).
  var sessionPhase = PipelinePhase.idle
  /// Whether the session's last phase was in flight. A terminal phase is then
  /// that dictation's end, never a hand-back press that hasn't started.
  var sessionBusy: Bool { !sessionPhase.isTerminal }
  /// Whether the session is bringing the mic up or recording
  /// (`PipelinePhase.isCapturing`): what a dictation link's toggle ends.
  var sessionCapturing: Bool { sessionPhase.isCapturing }
  /// Monotonic id for selection reads (`readSelection(id:)`), so only the
  /// active read can decide `.deciding`, even when reads resolve out of order.
  var nextReadID = 0
  /// The selection read still expected for the current `.deciding` press; nil
  /// once resolved, cancelled, or replaced.
  var activeReadID: Int?

  /// Whether a press of this router's is under way — its selection read, its
  /// recording, its transcription, its read or answer, its job. False only at
  /// rest (`.passthrough`), where a dictating key's presses go straight through.
  var isHandlingPress: Bool { mode != .passthrough }

  /// Whether the press recording now is a command's. The music pause leaves a
  /// command's recording alone (`MediaPauseGate`).
  var recordsCommand: Bool {
    if case .asking(.command, _, _, _) = mode { true } else { false }
  }

  /// What the pill shows while the session records or transcribes a job's
  /// spoken words, in place of "Transcribing": "Rewriting" for a rewrite's
  /// instruction, "Writing" for a composition's, "Working" for a command.
  /// Nil for anything else.
  var processingState: OverlayUIState? {
    switch mode {
    case .asking(let intent, _, _, _), .transcribing(let intent, _, _):
      switch intent {
      case .rewrite:
        .rewriting

      case .compose:
        .composing

      case .command:
        .commanding

      case .read, .ask:
        nil
      }

    default:
      nil
    }
  }

  /// A press of this router's or a busy session: an Escape's `inFlight` (`DictationKeyRouter`).
  var isBusy: Bool { isHandlingPress || sessionBusy }

  init() {
    // Every press starts from rest: the defaults above are the whole state.
  }

  mutating func beginSelectionRead() -> Int {
    nextReadID += 1
    activeReadID = nextReadID
    return nextReadID
  }

  mutating func cancelPendingRead() -> [Action] {
    guard let readID = activeReadID else {
      return []
    }
    activeReadID = nil
    return [.cancelSelectionRead(id: readID)]
  }

  /// A trigger key went down from idle. `holds`: its mode lets a press be a
  /// hold (anything but tap-only), so a read or ask starts the hold timer.
  mutating func press(
    key: TriggerKey, action: TriggerKeyAction, holds: Bool
  ) -> [Action] {
    switch mode {
    case .passthrough:
      switch action {
      // Off only reaches here when Settings turned the key off mid-press:
      // dictate, as it was bound to.
      case .dictate, .off:
        return [.forward(.press(key: key))]

      case .command, .compose:
        // Nothing to read: the press only has to prove itself.
        mode = .selected(Intent(action), "")
        return holds ? [.startHoldTimer] : []

      case .readAloud, .ask, .rewrite:
        let readID = beginSelectionRead()
        mode = .deciding(Intent(action), trigger: nil, ended: false)
        return holds ? [.readSelection(id: readID), .startHoldTimer] : [.readSelection(id: readID)]
      }

    case .speaking:
      // A press only arrives here when the gate was idle under the speech: an
      // answer, or a tapped read, which frees the gate as it starts.
      return interrupt(with: .stopSpeech, key: key, action: action)

    case .working:
      // Any press abandons a rewrite or a composition before it pastes, or a
      // command before its next step, as it stops a read:
      // a paste landing in the middle of whatever the press starts would be
      // the worse surprise. The gate is free here too.
      return interrupt(with: .stopJob, key: key, action: action)

    case let .transcribing(intent, _, started):
      // A press while the request is transcribing drops it, for the same reason.
      mode = .passthrough
      return (started ? [.forward(.cancel), .resetGate] : [.resetGate]) + intent.abandoned

    case .deciding(_, trigger: _, ended: true):
      // The press is over and the gate idle, only its read still out: this is a
      // fresh press, not one riding the old. Cancel any lingering read before
      // starting the new press so it can neither execute `⌘C` nor decide it.
      mode = .passthrough
      return cancelPendingRead() + press(key: key, action: action, holds: holds)

    case .deciding, .selected, .asking:
      // The gate belongs to the key down now; another press can't start.
      return []
    }
  }

  /// A press over a read, answer or rewrite running with the gate free: any
  /// key stops it (`stop`). A dictating key then dictates, as pressed; any
  /// other key's press armed the gate, and its key-up would latch something
  /// nobody started, swallowing the next press, so clear it instead.
  private mutating func interrupt(with stop: Action, key: TriggerKey, action: TriggerKeyAction) -> [Action] {
    mode = .passthrough
    switch action {
    case .dictate, .off:
      return [stop, .forward(.press(key: key))]

    case .readAloud, .ask, .rewrite, .compose, .command:
      return [stop, .resetGate]
    }
  }

  /// A gate command other than a press: `.release` (the gate's stop),
  /// `.cancel` (a combo), or `.cancelRecording` (a recovery reset).
  mutating func submit(_ command: DictationSession.Command) -> [Action] {
    switch mode {
    case .passthrough:
      return [.forward(command)]

    case let .deciding(intent, trigger, _):
      let cancelled = cancelPendingRead()
      if command == .cancelRecording {
        // The press is dropped with its read cancelled so it can neither touch
        // the pasteboard nor decide a later press.
        mode = .passthrough
        return cancelled + [.forward(command)]
      }
      mode = .deciding(intent, trigger: trigger, ended: true)
      return cancelled

    case .selected:
      // Let go, or a combo, before the press proved itself: nothing asked for.
      mode = .passthrough
      return command == .cancelRecording ? [.forward(command)] : []

    case let .asking(intent, selection, started, _):
      return asking(intent, selection, started: started, command)

    case let .transcribing(intent, _, started):
      return transcribing(intent, started: started, command)

    case .speaking, .working:
      let stop: Action = mode == .speaking ? .stopSpeech : .stopJob
      mode = .passthrough
      // A recovery reset still reaches the session, where it can only cancel a
      // live recording, and there isn't one.
      return command == .cancelRecording ? [stop, .forward(command)] : [stop]
    }
  }

  private mutating func asking(
    _ intent: Intent, _ selection: String, started: Bool, _ command: DictationSession.Command
  ) -> [Action] {
    switch command {
    case .release:
      return (started ? [.forward(.release)] : []) + beginTranscribing(intent, selection, started: started)

    case .cancel, .cancelRecording:
      mode = .passthrough
      // Unstarted, the session is still busy with the earlier dictation, which
      // a cancel would throw away. A recovery reset still goes through.
      return (started || command == .cancelRecording ? [.forward(command)] : []) + intent.abandoned

    case .press, .pressHandingBack, .pressInStyle:
      return []
    }
  }

  /// The request's recording ends and its transcription starts. A command's
  /// screen is read now (`.readScreen`), while it transcribes: the screen as
  /// it was when the user stopped speaking is what the command refers to,
  /// and the read's time overlaps the transcription's rather than adding to it.
  private mutating func beginTranscribing(_ intent: Intent, _ selection: String, started: Bool) -> [Action] {
    mode = .transcribing(intent, selection, started: started)
    return started && intent == .command ? [.readScreen] : []
  }

  private mutating func transcribing(
    _ intent: Intent, started: Bool, _ command: DictationSession.Command
  ) -> [Action] {
    switch command {
    case .cancel:
      mode = .passthrough
      return (started ? [.forward(.cancel)] : []) + intent.abandoned

    case .release, .cancelRecording:
      // Nothing is recording, so the session treats either as a no-op.
      return [.forward(command)]

    case .press, .pressHandingBack, .pressInStyle:
      return []
    }
  }

  /// The gate latched: the key came up quickly enough to be a tap (or, in
  /// tap-only mode, came up at all).
  mutating func keyLatched() -> [Action] {
    switch mode {
    case let .deciding(intent, trigger, ended):
      // Held past the delay, then let go before the gate's own threshold: a
      // short hold. A held ask (or rewrite) ends there, having asked nothing yet, so free the
      // gate this latch left behind: nothing later will, since `selectionResolved`
      // then finds the press ended and no session started to reach a terminal
      // phase. A read keeps going, as a tapped one does.
      if trigger == .hold, intent.records {
        mode = .deciding(intent, trigger: trigger, ended: true)
        return cancelPendingRead() + [.resetGate]
      }
      mode = .deciding(intent, trigger: .tap, ended: ended)
      return []

    case let .selected(intent, selection):
      return self.trigger(intent, selection, by: .tap)

    case let .asking(intent, selection, started, byHold: true):
      // Letting go of a held request ends it, before the gate's hold
      // threshold too; the latch holds no recording the user knows about.
      return (started ? [.forward(.release), .resetGate] : [.resetGate])
        + beginTranscribing(intent, selection, started: started)

    case .speaking:
      // A held read let go before the gate's threshold keeps playing, latched.
      // Free the gate, as a tapped read does, so the other keys still work.
      return [.resetGate]

    case .passthrough, .asking, .transcribing, .working:
      return []
    }
  }

  /// `holdDelay` passed since the press. Meaningful only while the key may
  /// still be down over a selection.
  mutating func holdElapsed() -> [Action] {
    switch mode {
    case .deciding(let intent, nil, false):
      mode = .deciding(intent, trigger: .hold, ended: false)
      return []

    case let .selected(intent, selection):
      return trigger(intent, selection, by: .hold)

    case .passthrough, .deciding, .asking, .transcribing, .speaking, .working:
      return []
    }
  }

  mutating func selectionResolved(_ selection: String?, id: Int) -> [Action] {
    guard id == activeReadID else {
      return []
    }
    activeReadID = nil
    guard case let .deciding(intent, trigger, ended) = mode else {
      return []
    }
    guard let selection, !ended else {
      mode = .passthrough
      // Nothing selected, or the press already over: nothing to do. A press
      // still holding the gate (down, or latched by a tap) would otherwise
      // swallow the key's next press, so clear it.
      return ended ? [] : [.resetGate]
    }
    if let trigger {
      return self.trigger(intent, selection, by: trigger)
    }
    mode = .selected(intent, selection)
    return []
  }

  private mutating func trigger(_ intent: Intent, _ selection: String, by trigger: Trigger) -> [Action] {
    switch intent {
    case .read:
      mode = .speaking
      // A tapped read frees the gate at once: a read can run for many
      // minutes, and the read key holding the gate all that time would leave
      // every other key — dictation's among them — dead until it ended. A
      // held read keeps it, so letting go stops the read.
      return trigger == .tap ? [.speak(selection), .resetGate] : [.speak(selection)]

    case .ask, .rewrite, .compose, .command:
      mode = .asking(intent, selection, started: !sessionBusy, byHold: trigger == .hold)
      // A command's screen is prepared now (`.prepareCommand`), while it's
      // spoken — and before the session is free to record it, if it isn't yet.
      let prepare: [Action] = intent == .command ? [.prepareCommand] : []
      return prepare + (sessionBusy ? [] : [.forward(.pressHandingBack(key: nil))])
    }
  }
}
