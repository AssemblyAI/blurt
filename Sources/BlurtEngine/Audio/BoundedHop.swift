// mutate-not-target: a race between the work, the deadline and cancellation; its mutants are scheduling races.
import Dispatch
import Synchronization

/// A hop onto a queue for blocking work that may not come back in time, or at
/// all.
///
/// `withCheckedContinuation` around `queue.async` waits for as long as the work
/// takes, and neither a deadline nor cancellation can end the wait: the
/// continuation resumes only when the block returns. That was fine while the
/// capture stack's cost was bounded by hardware. It isn't when Core Audio
/// stalls — measured 2026-12-19 with a USB interface as the default *output*
/// that had stopped answering: `AVCaptureSession.startRunning()` touches the
/// default output before it selects the microphone, each call to the dead
/// device waited out a 30 s HAL timeout, and the press sat in "Connecting to the
/// microphone" for minutes with no error, immune to a cancel.
///
/// So the wait is a race with three entrants — the work finishing, `expiry`
/// returning, the caller's task being cancelled — and the first one resumes the
/// caller. Work that loses still runs to completion, because nothing can
/// interrupt a blocked call; its result goes to `abandoned` on `queue` instead,
/// which is where a caller releases whatever the late work acquired.
enum BoundedHop {
  private final class Race<Value: Sendable>: Sendable {
    private enum Phase {
      case open
      case waiting(CheckedContinuation<Value?, Never>)
      case settled
    }

    private struct State {
      var phase = Phase.open
      var deadline: Task<Void, Never>?
    }

    private struct SettleOutcome {
      let won: Bool
      let waiter: CheckedContinuation<Value?, Never>?
      let deadline: Task<Void, Never>?
    }

    private let state = Mutex(State())

    var isSettled: Bool {
      state.withLock { current in
        if case .settled = current.phase {
          return true
        }
        return false
      }
    }

    /// Parks the caller and answers true, or resumes it with nil at once and
    /// answers false when the race was already settled (e.g. cancelled early).
    func wait(_ continuation: CheckedContinuation<Value?, Never>) -> Bool {
      let alreadySettled = state.withLock { state in
        guard case .open = state.phase else {
          return true
        }
        state.phase = .waiting(continuation)
        return false
      }
      if alreadySettled {
        continuation.resume(returning: nil)
        return false
      }
      return true
    }

    /// Registers `task` to be cancelled as soon as the race settles — or
    /// cancels it immediately if the race already settled.
    func setDeadline(_ task: Task<Void, Never>) {
      let alreadySettled = state.withLock { state in
        if case .settled = state.phase {
          return true
        }
        state.deadline = task
        return false
      }
      if alreadySettled {
        task.cancel()
      }
    }

    /// Ends the race with `value`, cancelling any pending deadline, and answers
    /// false when it had already ended.
    func settle(_ value: Value?) -> Bool {
      let outcome = state.withLock { state -> SettleOutcome in
        let deadline = state.deadline
        state.deadline = nil
        switch state.phase {
        case .open:
          state.phase = .settled
          return SettleOutcome(won: true, waiter: nil, deadline: deadline)

        case .waiting(let continuation):
          state.phase = .settled
          return SettleOutcome(won: true, waiter: continuation, deadline: deadline)

        case .settled:
          return SettleOutcome(won: false, waiter: nil, deadline: deadline)
        }
      }
      outcome.deadline?.cancel()
      outcome.waiter?.resume(returning: value)
      return outcome.won
    }
  }

  /// Runs `work` on `queue` and answers its value, or nil when `expiry` returned
  /// or the task was cancelled first. Then `abandoned` gets the value once the
  /// work does finish, on `queue`. If the race settles before `work` begins on
  /// `queue`, `work` is skipped altogether.
  static func run<Value: Sendable>(
    on queue: DispatchQueue,
    until expiry: @escaping @Sendable () async -> Void,
    abandoned: @escaping @Sendable (Value) -> Void,
    _ work: @escaping @Sendable () -> Value
  ) async -> Value? {
    let race = Race<Value>()
    return await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        // Parked before the work is enqueued, so the work can never settle a
        // race nobody is waiting on and lose its value.
        guard race.wait(continuation) else {
          return
        }
        let deadline = Task {
          await expiry()
          // Cancelled means the work or cancellation won; its sleep just returned early.
          guard !Task.isCancelled else {
            return
          }
          _ = race.settle(nil)
        }
        race.setDeadline(deadline)
        queue.async {
          guard !race.isSettled else {
            return
          }
          let value = work()
          if !race.settle(value) {
            abandoned(value)
          }
        }
      }
    } onCancel: {
      _ = race.settle(nil)
    }
  }
}
