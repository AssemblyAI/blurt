import Foundation

// MARK: - The handshake's vocabulary
//
// The states, events and actions `PressHandshake` is written in. Values only,
// so a test states a row as "this event, in this state, lands here and asks
// for these".

extension PressHandshake {
  package nonisolated enum State: Sendable, Equatable {
    case idle
    /// If a second tap arrives before the app answers, wait for its
    /// dictation ID so the release cannot overwrite the pending press.
    case pressing(id: UUID, sentAt: Date, resent: Bool, stopWanted: Bool)
    /// The app started a dictation for our press; `phase` is the last it
    /// published for it.
    case owned(dictation: UUID, phase: PhaseSnapshot.State)
    /// Our release or cancel is out. `dictation` is nil only for a cancel sent
    /// before the press was answered.
    case stopping(id: UUID, dictation: UUID?, sentAt: Date, resent: Bool)
    /// A dictation another keyboard or hands-free started. A tap on
    /// the checkmark finishes it using the ID the app supplied.
    case foreign(dictation: UUID)
    /// A press would not record; the next tap hops with the reason.
    case unready(FailureReason)
  }

  package nonisolated enum Event: Sendable, Equatable {
    /// Current readiness and the dictation visible at the time of the tap.
    case micTapped(ready: Bool, reason: FailureReason?, phase: PhaseSnapshot.State, inFlight: DictationRef?)
    /// The × key, and only that: a flip over the orb is `undoBeforeRecording`.
    case cancelTapped(processing: UUID?)
    /// The model wrote the press; the id and stamp start its deadline.
    case pressSent(id: UUID, at: Date)
    case ack(CommandAck)
    /// A phase the app published. Its `answers` and `dictation` are what matter here.
    case phase(PhaseSnapshot)
    case stopSent(id: UUID, at: Date)
    case cancelSent(id: UUID, at: Date)
    /// The clock, on the same scale as the stamps above.
    case tick(now: Date)
    /// The app's readiness record changed, or is gone. `KeyboardModel` also
    /// feeds the current record in on its 4 s heartbeat
    /// (`SharedStore.keyboardHeartbeatInterval`), so a dead app is noticed.
    case stateChanged(ListeningState?)
  }

  package nonisolated enum Action: Sendable, Equatable {
    case sendPress
    /// The same press again, same id: a Darwin notification can be missed.
    case resendPress(id: UUID)
    /// The same release or cancel again, same id.
    case resendStop(id: UUID)
    /// A release; nil when the dictation has no name yet.
    case sendRelease(dictation: UUID?)
    case sendCancel(dictation: UUID?)
    case showConnecting
    case show(FailureReason)
    case hop(FailureReason?)
    /// The warning haptic: the words are still being made, nothing to press.
    case buzz
    case nothing
  }
}
