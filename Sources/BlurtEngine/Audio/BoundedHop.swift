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
/// microphone" for minutes with no error, immune to Escape.
///
/// So the wait is a race with three entrants — the work finishing, `expiry`
/// returning, the caller's task being cancelled — and the first one resumes the
/// caller. Work that loses still runs to completion, because nothing can
/// interrupt a blocked call; its result goes to `abandoned` on `queue` instead,
/// which is where a caller releases whatever the late work acquired.
enum BoundedHop {
  private final class Race<Value: Sendable>: Sendable {
    private enum State {
      case open
      case waiting(CheckedContinuation<Value?, Never>)
      case settled
    }

    private let state = Mutex(State.open)

    /// Parks the caller, or resumes it with nil at once when the race was
    /// already settled: a task cancelled before it got here.
    func wait(_ continuation: CheckedContinuation<Value?, Never>) {
      let alreadySettled = state.withLock { state in
        guard case .open = state else {
          return true
        }
        state = .waiting(continuation)
        return false
      }
      if alreadySettled {
        continuation.resume(returning: nil)
      }
    }

    /// Ends the race with `value`, answering false when it had already ended.
    func settle(_ value: Value?) -> Bool {
      let outcome = state.withLock { state -> (won: Bool, waiter: CheckedContinuation<Value?, Never>?) in
        switch state {
        case .open:
          state = .settled
          return (true, nil)

        case .waiting(let continuation):
          state = .settled
          return (true, continuation)

        case .settled:
          return (false, nil)
        }
      }
      outcome.waiter?.resume(returning: value)
      return outcome.won
    }
  }

  /// Runs `work` on `queue` and answers its value, or nil when `expiry` returned
  /// or the task was cancelled first. Then `abandoned` gets the value once the
  /// work does finish, on `queue`.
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
        race.wait(continuation)
        let deadline = Task {
          await expiry()
          // Cancelled means the work won; its sleep just returned early.
          guard !Task.isCancelled else {
            return
          }
          _ = race.settle(nil)
        }
        queue.async {
          let value = work()
          deadline.cancel()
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
