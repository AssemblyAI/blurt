import Dispatch
import Synchronization

// The device-free half of the recorder's interruption watch (issue #573): the
// report-once latch, the frame-stall tick, and the timer that drives it, behind
// an injectable `Schedule`. `CaptureSessionRecorder+Interruption` owns only what
// needs AVFoundation — the notification observers and the frame count — so the
// timer wiring that used to live there (armed, ticking, cancelled on a stop or
// a report, and on `deinit`) is unit-tested here on a hand-driven ticker.
extension CaptureInterruption {
  /// What drives a `Watchdog`'s ticks and can be stopped: a `DispatchSourceTimer`
  /// in production (`DispatchTicker`), a ticker the test fires by hand.
  protocol Ticker: Sendable {
    func cancel()
  }

  /// When a watchdog ticks, what time it reads, and what starts the ticks.
  struct Schedule: Sendable {
    let interval: Duration
    let now: @Sendable () -> ContinuousClock.Instant
    /// Starts ticking every `interval`, calling the closure; the result stops it.
    let start: @Sendable (_ interval: Duration, _ tick: @escaping @Sendable () -> Void) -> any Ticker

    /// The recorder's: every `watchdogInterval`, on `queue` — the delivery queue,
    /// beside the delegate whose count each tick reads.
    static func live(on queue: DispatchQueue) -> Self {
      Self(
        interval: CaptureInterruption.watchdogInterval,
        now: { .now },
        start: { interval, tick in DispatchTicker(queue: queue, interval: interval, tick: tick) }
      )
    }
  }

  /// A repeating `DispatchSourceTimer`. The timer sits in a `Mutex` because the
  /// type predates `Sendable`; `cancel()` is the only thing done to it after it
  /// starts, and `deinit` does it too, so a ticker dropped without a cancel
  /// still stops.
  final class DispatchTicker: Ticker {
    private let timer: Mutex<any DispatchSourceTimer>

    init(queue: DispatchQueue, interval: Duration, tick: @escaping @Sendable () -> Void) {
      let step = DispatchTimeInterval.milliseconds(Int(interval.milliseconds))
      let source = DispatchSource.makeTimerSource(queue: queue)
      source.schedule(deadline: .now() + step, repeating: step)
      source.setEventHandler(handler: tick)
      // Activated before it is stored: libdispatch traps on releasing a source
      // that was never activated.
      source.activate()
      timer = Mutex(source)
    }

    func cancel() {
      timer.withLock { $0.cancel() }
    }

    deinit {
      cancel()
    }
  }

  /// Reports, once, the first sign that a running capture ended without a stop:
  /// a signal the recorder passes to `report` (a disconnect, a runtime error),
  /// or the frame count standing still for `stallTimeout`, read on each tick.
  ///
  /// The first report takes the handler and stops the ticks, so a second signal
  /// — a disconnect usually raises a runtime error too — finds nothing to call.
  /// `cancel()` (a stop) and `deinit` (a dropped recorder) stop the ticks the
  /// same way, without a report.
  final class Watchdog: Sendable {
    typealias Handler = @Sendable (Reason) -> Void

    private struct State {
      /// Nil once reported or cancelled.
      var handler: Handler?
      var stall: StallWatch
      /// Nil until `init` has started it, and again once stopped.
      var ticker: (any Ticker)?

      /// Ends the watch: takes the handler, if any is left, and stops the ticks.
      mutating func end() -> Handler? {
        ticker?.cancel()
        ticker = nil
        defer { handler = nil }
        return handler
      }
    }

    private let state: Mutex<State>
    private let frames: @Sendable () -> Int?
    private let now: @Sendable () -> ContinuousClock.Instant

    /// Arms the watch and starts the ticks. `frames` reads the capture's
    /// delivered-frame count, or nil once the capture is gone (a recorder that
    /// has started to deallocate); it is called outside this watchdog's lock, so
    /// it may take the recorder's own.
    ///
    /// The recorder arms the watch from its own method, so the first reading
    /// finds it alive; were it nil, zero is a safe baseline, because the first
    /// tick to read a count resets the stall clock unless that count is zero too.
    init(schedule: Schedule, frames: @escaping @Sendable () -> Int?, handler: @escaping Handler) {
      self.frames = frames
      now = schedule.now
      state = Mutex(State(handler: handler, stall: StallWatch(frames: frames() ?? 0, at: schedule.now()), ticker: nil))
      let ticker = schedule.start(schedule.interval) { [weak self] in
        self?.tick()
      }
      // A report can land before the ticker is stored — a first tick is an
      // interval away, but a fast one is not impossible — and would have had no
      // ticker to stop. Stop it here instead.
      let reported = state.withLock { state in
        state.ticker = ticker
        return state.handler == nil
      }
      if reported {
        ticker.cancel()
      }
    }

    /// Reports `reason`, if nothing has been reported yet and the watch wasn't
    /// cancelled. The handler runs on the caller's thread, outside the lock.
    func report(_ reason: Reason) {
      let handler = state.withLock { $0.end() }
      handler?(reason)
    }

    /// Ends the watch without a report — a stop's first step.
    func cancel() {
      _ = state.withLock { $0.end() }
    }

    /// One tick: has the frame count stood still for the stall timeout?
    ///
    /// A tick that finds the capture gone is skipped: it has no reading, so it
    /// neither reports nor moves the stall clock. (Reading 0 instead would look
    /// like progress from a capture that had been delivering, and reset it.)
    func tick() {
      guard let count = frames() else {
        return
      }
      let instant = now()
      let stalled = state.withLock { state in
        guard state.handler != nil else {
          return false  // mutate-ok: after end(), even a stall report has no handler to call
        }
        return state.stall.observe(frames: count, at: instant)
      }
      if stalled {
        report(.framesStalled)
      }
    }

    deinit {
      cancel()
    }
  }
}
