import BlurtEngine
import Foundation

/// One controller's scheduled work. Callbacks capture the model weakly, so
/// waiting for a heartbeat or a deadline never keeps the keyboard alive.
@MainActor
final class KeyboardTimers {
  private(set) var heartbeat: Task<Void, Never>?
  private(set) var leaving: Task<Void, Never>?
  private(set) var noticeClock: Task<Void, Never>?
  private(set) var ticks: [Task<Void, Never>] = []
  private var ticking: UUID?
  private var noticeDwell: Task<Void, Never>?

  func startHeartbeat(on clock: any Clock<Duration>, beat: @escaping () -> Void) {
    heartbeat?.cancel()
    heartbeat = Task {
      while !Task.isCancelled {
        beat()
        try? await clock.sleep(for: .seconds(SharedStore.keyboardHeartbeatInterval))
      }
    }
  }

  /// Clear the handle so returning to the same phase restarts its clock.
  /// A stop still awaiting an answer keeps its retry and leave deadlines.
  func stopVisibleWork() {
    heartbeat?.cancel()
    heartbeat = nil
    noticeClock?.cancel()
    noticeClock = nil
  }

  func scheduleLeave(on clock: any Clock<Duration>, leave: @escaping () -> Void) {
    cancelLeave()
    leaving = Task {
      try? await clock.sleep(for: .seconds(KeyboardModel.leaveGrace))
      if !Task.isCancelled { leave() }
    }
  }

  func cancelLeave() {
    leaving?.cancel()
    leaving = nil
  }

  func cancelDwell() {
    noticeDwell?.cancel()
    noticeDwell = nil
  }

  func scheduleDwell(for phase: PhaseSnapshot, on clock: any Clock<Duration>, dismiss: @escaping () -> Void) {
    cancelDwell()
    guard let seconds = phase.noticeDwellSeconds else {
      return
    }
    noticeDwell = Task {
      try? await clock.sleep(for: .seconds(seconds))
      if !Task.isCancelled { dismiss() }
    }
  }

  /// The countdown updates each second. The processing hint changes only once.
  func runNoticeClock(
    for phase: PhaseSnapshot, clock: any Clock<Duration>, now: @escaping () -> Date, update: @escaping () -> Void
  ) {
    noticeClock?.cancel()
    noticeClock = nil
    let due: Date
    switch phase.state {
    case .recording:
      guard let since = phase.recordingSince else {
        return
      }
      due = since.addingTimeInterval(RecordingLimits.autoReleaseSeconds - VoiceNotice.countdownWindow)

    case .processing:
      due = phase.at.addingTimeInterval(VoiceNotice.transcribingPatience)

    case .idle, .connecting, .pasted, .copied, .error:
      return
    }
    noticeClock = Task {
      try? await clock.sleep(for: .seconds(max(0, due.timeIntervalSince(now()))))
      while !Task.isCancelled {
        update()
        if phase.state != .recording { break }
        try? await clock.sleep(for: .seconds(1))
      }
    }
  }

  /// Retry and deadline are measured from the original command, even
  /// when the same handshake is observed again.
  func syncTicks(
    for handshake: PressHandshake, clock: any Clock<Duration>, now: @escaping () -> Date, tick: @escaping () -> Void
  ) {
    let awaiting = handshake.pressID ?? handshake.stopID
    guard awaiting != ticking else {
      return
    }
    cancelTicks()
    ticking = awaiting
    guard let sentAt = handshake.awaitingSince else {
      return
    }
    let deadline = handshake.pressID != nil ? handshake.pressDeadline : handshake.stopDeadline
    ticks = [handshake.retryDelay, deadline].map { delay in
      let due = sentAt.addingTimeInterval(delay)
      return Task {
        try? await clock.sleep(for: .seconds(max(0, due.timeIntervalSince(now()))))
        if !Task.isCancelled { tick() }
      }
    }
  }

  func cancelTicks() {
    ticks.forEach { $0.cancel() }
    ticks = []
    ticking = nil
  }

  deinit {
    heartbeat?.cancel()
    leaving?.cancel()
    noticeDwell?.cancel()
    noticeClock?.cancel()
    ticks.forEach { $0.cancel() }
  }
}

extension PressHandshake {
  /// When the command the handshake is waiting on went out.
  var awaitingSince: Date? {
    switch state {
    case .pressing(_, let sentAt, _, _), .stopping(_, _, let sentAt, _):
      sentAt

    case .idle, .owned, .foreign, .unready:
      nil
    }
  }
}
