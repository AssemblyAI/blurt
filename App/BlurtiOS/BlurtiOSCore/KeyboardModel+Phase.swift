import BlurtEngine
import Foundation
import UIKit

// MARK: - What comes back from the app: phase, results, haptics

extension KeyboardModel {
  /// Words may be on their way to this keyboard: a dictation of its own is
  /// in flight or being stopped, or the app is transcribing one.
  package var expectsResult: Bool {
    handshake.isOwned || handshake.stopID != nil || snapshot.state == .processing
  }

  package func phaseChanged() {
    guard let current = store.read(PhaseSnapshot.self, forKey: BlurtShared.Key.phase) else {
      return
    }
    apply(current.isStale(now: now()) ? .idle : current)
    closeHiddenStylePicker()
    // The result's own signal can be missed, or held while this process was
    // suspended: a phase that says the words are being made, or were, is
    // one more moment to look for them.
    if expectsResult { resultArrived() }
  }

  /// Reconciles `snapshot` against `Key.phase` when `Signal.phase` was missed
  /// or the held snapshot has expired.
  package func syncPhaseFromStore() {
    guard let current = store.read(PhaseSnapshot.self, forKey: BlurtShared.Key.phase) else {
      return
    }
    if let dismissedNoticeAt, current.at == dismissedNoticeAt {
      return
    }
    if current.at > snapshot.at {
      phaseChanged()
      return
    }
    guard current.at == snapshot.at, snapshot.state != .idle else {
      return
    }
    readListeningState()
    let appGone = listeningState.map { $0.leaseUntil <= now() } ?? true
    if current.isStale(now: now()) || (appGone && current.noticeDwellSeconds == nil) {
      phaseChanged()
    }
  }

  package func apply(_ current: PhaseSnapshot, haptics wantsHaptics: Bool = true) {
    // A notice the keyboard already let go of (its dwell ran out) is not
    // replayed by a second read of the same snapshot.
    if let dismissedNoticeAt, current.at == dismissedNoticeAt {
      return
    }
    let previous = snapshot.state
    // A dictation in flight belongs to an app that is there to run it: with
    // the app gone — its lease lapsed, or no record at all — the picture is
    // idle, not a mic nobody can stop. A record merely not ready (the window
    // closed or interrupted) is an app alive to end the dictation itself.
    var current = current
    readListeningState()
    let appGone = listeningState.map { $0.leaseUntil <= now() } ?? true
    if appGone, current.noticeDwellSeconds == nil, current.state != .idle { current = .idle }
    showSnapshot(current)
    if wantsHaptics, current.state != previous { haptics(from: previous, to: current.state) }
    // The handshake follows the phase as shown: the press it answers, the
    // dictation it names, the end of one.
    perform(handshake.handle(.phase(current), now: now()))
    // A notice is over after its dwell: the Mac pill fades out, this orb goes
    // back to its resting circle. Only the picture settles — the line for an
    // error stays (`heldError`) until the next tap.
    dismissedNoticeAt = nil
    timers.scheduleDwell(for: current, on: clock) { [weak self] in
      self?.dismissedNoticeAt = current.at
      self?.showSnapshot(.idle)
    }
    if current.state != previous || timers.noticeClock == nil {
      timers.runNoticeClock(for: current, clock: clock, now: now) { [weak self] in self?.noticeTick += 1 }
    }
  }

  package func resultArrived() {
    guard isOnScreen else {
      return
    }
    mailbox.receive(into: proxy, now: now(), insert: insertDictation)
  }

  /// Both routes validate their recipient before inserting at the live cursor.
  func insertDictation(_ text: String, into proxy: any UITextDocumentProxy) {
    let secure = proxy.isPasswordField
    let insertion = InsertionSeparator.forInsertion(
      text,
      after: secure ? nil : proxy.documentContextBeforeInput,
      before: secure ? nil : proxy.documentContextAfterInput,
      replacing: secure ? nil : proxy.selectedText
    )
    if !insertion.isEmpty { proxy.insertText(insertion) }
    resultLandedAt = now()
  }

  package func haptics(from previous: PhaseSnapshot.State, to state: PhaseSnapshot.State) {
    guard hasFullAccess else {
      return
    }
    switch state {
    case .recording:
      UIImpactFeedbackGenerator(style: .medium).impactOccurred()

    case .processing where previous == .recording:
      UIImpactFeedbackGenerator(style: .light).impactOccurred()

    case .pasted, .copied:
      UINotificationFeedbackGenerator().notificationOccurred(.success)

    case .error:
      UINotificationFeedbackGenerator().notificationOccurred(.error)

    case .idle, .connecting, .processing:
      break
    }
  }
}
