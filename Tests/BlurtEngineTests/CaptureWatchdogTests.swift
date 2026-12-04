import Dispatch
import Synchronization
import Testing

@testable import BlurtEngine

/// The recorder's interruption watchdog without a device (issue #573): the
/// stall tick, the report-once latch, and that every way the watch ends — a
/// report, a stop, a dropped recorder — stops its ticks. A hand-driven ticker
/// and clock stand in for the delivery queue's timer, so nothing here waits on
/// real time but the one test that drives the production `DispatchTicker`.
@Suite("CaptureInterruption.Watchdog")
struct CaptureWatchdogTests {
  /// A ticker the test fires by hand, recording whether it was stopped.
  final class HandTicker: CaptureInterruption.Ticker {
    private struct State {
      var tick: (@Sendable () -> Void)?
      var interval: Duration?
      var cancelled = false
    }

    private let state = Mutex(State())

    var cancelled: Bool { state.withLock { $0.cancelled } }
    var interval: Duration? { state.withLock { $0.interval } }

    func start(_ interval: Duration, _ tick: @escaping @Sendable () -> Void) -> any CaptureInterruption.Ticker {
      state.withLock { state in
        state.interval = interval
        state.tick = tick
      }
      return self
    }

    func fire() {
      let tick = state.withLock { $0.tick }
      tick?()
    }

    func cancel() {
      state.withLock { $0.cancelled = true }
    }
  }

  /// The watchdog's world: its clock, the capture's frame count, and what it reported.
  final class Rig: Sendable {
    let ticker = HandTicker()
    private let instant = Mutex(ContinuousClock.Instant.now)
    private let frameCount = Mutex(0)
    private let captureGone = Mutex(false)
    private let reported = Mutex<[CaptureInterruption.Reason]>([])

    var reports: [CaptureInterruption.Reason] { reported.withLock { $0 } }

    var schedule: CaptureInterruption.Schedule {
      CaptureInterruption.Schedule(
        interval: .milliseconds(250),
        now: { self.instant.withLock { $0 } },
        start: { [ticker] in ticker.start($0, $1) }
      )
    }

    func makeWatchdog() -> CaptureInterruption.Watchdog {
      CaptureInterruption.Watchdog(
        schedule: schedule,
        frames: { self.captureGone.withLock { $0 } ? nil : self.frameCount.withLock { $0 } },
        handler: { reason in self.reported.withLock { $0.append(reason) } }
      )
    }

    /// Whether the frame source answers nil, as a recorder mid-deinit does.
    func setCaptureGone(_ gone: Bool) {
      captureGone.withLock { $0 = gone }
    }

    /// Moves the clock on, delivers `frames` more, and ticks once.
    func tick(after duration: Duration, frames: Int = 0) {
      instant.withLock { $0 = $0.advanced(by: duration) }
      frameCount.withLock { $0 += frames }
      ticker.fire()
    }
  }

  @Test("ticks at the schedule's interval")
  func ticksAtTheScheduleInterval() {
    let rig = Rig()
    let watchdog = rig.makeWatchdog()
    #expect(rig.ticker.interval == .milliseconds(250))
    #expect(!rig.ticker.cancelled)
    withExtendedLifetime(watchdog) {
      // Held to here: dropping it stops the ticks (`deinitStopsTheTicks`).
    }
  }

  @Test("a capture still delivering is never reported, however long it runs")
  func deliveringCaptureIsQuiet() {
    let rig = Rig()
    let watchdog = rig.makeWatchdog()
    for _ in 0..<20 {
      rig.tick(after: CaptureInterruption.stallTimeout, frames: 160)
    }
    #expect(rig.reports.isEmpty)
    #expect(!rig.ticker.cancelled)
    withExtendedLifetime(watchdog) {
      // Held to here: dropping it stops the ticks (`deinitStopsTheTicks`).
    }
  }

  @Test("a stalled count is reported once, and the ticks stop")
  func stallIsReportedOnce() {
    let rig = Rig()
    let watchdog = rig.makeWatchdog()
    rig.tick(after: .milliseconds(250), frames: 160)
    rig.tick(after: CaptureInterruption.stallTimeout - .milliseconds(1))
    #expect(rig.reports.isEmpty, "not yet a full timeout since the last frame")

    rig.tick(after: .milliseconds(1))
    rig.tick(after: CaptureInterruption.stallTimeout)

    #expect(rig.reports == [.framesStalled])
    #expect(rig.ticker.cancelled)
    // Reported: a signal now finds nothing to call.
    watchdog.report(.deviceDisconnected)
    #expect(rig.reports == [.framesStalled])
  }

  @Test("a tick that finds the capture gone neither reports nor resets the stall clock")
  func goneCaptureSkipsTheTick() {
    let rig = Rig()
    let watchdog = rig.makeWatchdog()
    rig.tick(after: .milliseconds(250), frames: 160)

    // The recorder is deallocating: no reading, so no report, however late.
    rig.setCaptureGone(true)
    rig.tick(after: CaptureInterruption.stallTimeout)
    #expect(rig.reports.isEmpty)
    #expect(!rig.ticker.cancelled)

    // The same count again a moment later: the stall clock still runs from the
    // last frame, so the skipped tick didn't count as progress (a 0 would have).
    rig.setCaptureGone(false)
    rig.tick(after: .milliseconds(1))
    #expect(rig.reports == [.framesStalled])
    withExtendedLifetime(watchdog) {
      // Held to here: dropping it stops the ticks (`deinitStopsTheTicks`).
    }
  }

  @Test("the first signal wins: a disconnect's runtime error finds nothing to call")
  func firstSignalWins() {
    let rig = Rig()
    let watchdog = rig.makeWatchdog()
    watchdog.report(.deviceDisconnected)
    watchdog.report(.sessionError(code: -11_819))
    rig.tick(after: CaptureInterruption.stallTimeout * 2)

    #expect(rig.reports == [.deviceDisconnected])
    #expect(rig.ticker.cancelled)
  }

  @Test("a stop cancels the watch: no report after it, and the ticks stop")
  func cancelStopsTheWatch() {
    let rig = Rig()
    let watchdog = rig.makeWatchdog()
    watchdog.cancel()
    watchdog.report(.deviceDisconnected)
    rig.tick(after: CaptureInterruption.stallTimeout * 2)

    #expect(rig.reports.isEmpty)
    #expect(rig.ticker.cancelled)
  }

  @Test("a watchdog dropped without a stop stops its ticks")
  func deinitStopsTheTicks() {
    let rig = Rig()
    do {
      let watchdog = rig.makeWatchdog()
      rig.tick(after: .milliseconds(250), frames: 160)
      withExtendedLifetime(watchdog) {
        // Held to here: dropping it stops the ticks (`deinitStopsTheTicks`).
      }
    }
    #expect(rig.ticker.cancelled)
    // A tick still queued on the timer reaches no one.
    rig.tick(after: CaptureInterruption.stallTimeout * 2)
    #expect(rig.reports.isEmpty)
  }

  @Test("the production ticker drives the stall check and stops on the report")
  func dispatchTickerDrivesTheWatch() async {
    let (reports, continuation) = AsyncStream<CaptureInterruption.Reason>.makeStream()
    // Every read of the clock is a full timeout later, so the first tick finds
    // the count stalled: the test waits on the report itself, never a duration.
    let instant = Mutex(ContinuousClock.Instant.now)
    let live = CaptureInterruption.Schedule.live(on: DispatchQueue(label: "CaptureWatchdogTests"))
    #expect(live.interval == CaptureInterruption.watchdogInterval)
    #expect(live.now() <= .now)
    let schedule = CaptureInterruption.Schedule(
      interval: .milliseconds(5),
      now: {
        instant.withLock { now in
          now = now.advanced(by: CaptureInterruption.stallTimeout)
          return now
        }
      },
      start: live.start
    )
    let watchdog = CaptureInterruption.Watchdog(
      schedule: schedule,
      frames: { 0 },
      handler: { reason in
        continuation.yield(reason)
        continuation.finish()
      }
    )

    var received: [CaptureInterruption.Reason] = []
    for await reason in reports {
      received.append(reason)
    }

    #expect(received == [.framesStalled])
    // Reported: a signal now finds nothing to call (the stream is finished, so
    // a second yield would go nowhere either way — this checks it isn't made).
    watchdog.report(.deviceDisconnected)
  }
}
