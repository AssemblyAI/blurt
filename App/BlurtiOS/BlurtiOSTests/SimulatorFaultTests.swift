#if targetEnvironment(simulator)
  import BlurtEngine
  import Foundation
  import Testing

  @testable import BlurtiOS
  @testable import BlurtiOSCore

  /// Off the main actor, which the target makes every test's default: the
  /// source under test is nonisolated, and this is the target's one suite
  /// under a `.timeLimit`, so each hop back onto a main actor queued behind
  /// the whole parallel run counted against it. Under the address sanitizer
  /// that alone ran `silentFrames` — every step synchronous, its one wait
  /// bounded at 30 s — past the minute (run 46157690110).
  @Suite("Simulator faults", .timeLimit(.minutes(1)))
  nonisolated struct SimulatorFaultTests {
    private typealias Fault = SimulatorAudioSource.Fault

    /// A 100 ms chunk with sound in it.
    private static let live = [Int16](repeating: 1_000, count: 1_600).withUnsafeBufferPointer { Data(buffer: $0) }

    /// A timed fault's delay on its `TestClock` (`timed`, `step`): one second
    /// of virtual time, so the fault waits on the test rather than on a runner
    /// that may stall for longer than `next` waits. (A whole second, because
    /// `sleeping(on:for:)` matches the deadline exactly.)
    private static let delay = Duration.seconds(1)

    /// The next event, or nil if none arrives in time — a failed test, not a hung one.
    /// Every caller expects an event, so `within` only bounds a hang: 30 s, as
    /// `until`'s is, rather than 3 s a stalled runner can outlast.
    private static func next(
      _ events: AsyncStream<SourceEvent>,
      within: Duration = .seconds(30)
    ) async -> SourceEvent? {
      await withTaskGroup(of: SourceEvent?.self) { group in
        group.addTask {
          var iterator = events.makeAsyncIterator()
          return await iterator.next()
        }
        group.addTask {
          try? await Task.sleep(for: within)  // wall-clock-ok: the hang bound `within` names
          return nil
        }
        let first = await group.next().flatMap(\.self)
        group.cancelAll()
        return first
      }
    }

    /// A source with a timed fault, on a `TestClock` the test steps.
    private static func timed(_ fault: Fault) -> (SimulatorAudioSource, TestClock) {
      let clock = TestClock()
      return (SimulatorAudioSource(fault: fault, usesMicrophone: false, clock: clock), clock)
    }

    /// `parked(on:for:)` (Ledger.swift) for this suite: the same bounded poll,
    /// but off the main actor. That one is `until`, which is `@MainActor`, so
    /// each call queued behind the whole parallel run and counted against the
    /// `.timeLimit` — the hop the suite was moved off the main actor to lose.
    /// `silentFrames` makes thirty-one of them, and timed out on a loaded
    /// runner with nothing in it hung (run 50863695259).
    private static func sleeping(on clock: TestClock, for duration: Duration) async -> Bool {
      let deadline = ContinuousClock.now + .seconds(30)
      while ContinuousClock.now < deadline {
        if clock.sleepingFor.contains(duration) {
          return true
        }
        // wall-clock-ok: the poll's own tick; the loop is bounded only against a hang
        try? await Task.sleep(for: .milliseconds(10))
      }
      return clock.sleepingFor.contains(duration)
    }

    /// Fires the fault's next sleep, once it has actually parked on the clock.
    private static func step(_ clock: TestClock) async {
      #expect(await sleeping(on: clock, for: delay))
      clock.advance(by: delay)
    }

    /// What `start()` throws, or nil when it doesn't.
    private static func startFailure(_ source: SimulatorAudioSource) async -> (any Error)? {
      do {
        _ = try await source.start()
        return nil
      } catch {
        return error
      }
    }

    @Test("every BLURT_SIM_FAULT value parses, and nothing else does")
    func parse() {
      #expect(Fault.parse("refuseStart") == .refuseStart)
      #expect(Fault.parse("silentFrames") == .silentFrames)
      #expect(Fault.parse("refuseBackgroundStart") == .refuseBackgroundStart)
      #expect(Fault.parse("interruptAfter:2") == .interruptAfter(seconds: 2))
      #expect(Fault.parse("runtimeErrorAfter:0.5") == .runtimeErrorAfter(seconds: 0.5))
      #expect(Fault.parse("routeChangeAfter:0") == .routeChangeAfter(seconds: 0))
      #expect(Fault.parse("") == nil)
      #expect(Fault.parse("refuseStart:2") == nil)
      #expect(Fault.parse("interruptAfter") == nil)
      #expect(Fault.parse("interruptAfter:") == nil)
      #expect(Fault.parse("interruptAfter:-1") == nil)
      #expect(Fault.parse("interruptAfter:soon") == nil)
      #expect(Fault.parse("explode") == nil)
      #expect(Fault.environmentKey == "BLURT_SIM_FAULT")
      #expect(Fault.interruptAfter(seconds: 2).delay == 2)
      #expect(Fault.silentFrames.delay == nil)
    }

    @Test("refuseStart: every start throws the simulator's configure failure")
    func refuseStart() async throws {
      let source = SimulatorAudioSource(fault: .refuseStart, usesMicrophone: false)
      await #expect(throws: ListeningSourceFailure.configureFailed(code: Fault.errorCode)) { try await source.open() }
      #expect(!source.isOpen)
      // A hold on a window that never opened is nothing, by design; a press finds no window.
      try await source.hold()
      let failure = await Self.startFailure(source)
      #expect(CaptureFailure.reason(for: try #require(failure)) == .sessionOff, "no window: never opened")
    }

    @Test("refuseBackgroundStart: the window opens and holds; a parked press is refused, typed")
    func refuseBackgroundStart() async throws {
      let source = SimulatorAudioSource(fault: .refuseBackgroundStart, usesMicrophone: false)
      try await source.open()
      #expect(source.isOpen)
      _ = try await source.start()
      #expect(source.stop() == 0)
      await source.park()
      #expect(source.isOpen)
      let failure = try #require(await Self.startFailure(source))
      #expect(CaptureFailure.reason(for: failure) == .needsForeground)
      #expect(CaptureFailure.sentence(for: failure) == "Open Blurt to start the microphone.")
      if case BlurtError.audioCaptureFailed(let underlying) = failure {
        #expect(underlying as? ListeningSourceFailure == .backgroundStartRefused(code: Fault.backgroundRefusalCode))
      } else {
        Issue.record("not the engine's wrapper: \(failure)")
      }
      try await source.hold()
      _ = try await source.start()
      _ = source.stop()
      await source.close()
    }

    @Test("silentFrames: an utterance of zeros trips the watchdog after the start's grace, and the zeros still flow")
    func silentFrames() async throws {
      let clock = TestClock()
      let source = SimulatorAudioSource(fault: .silentFrames, clock: clock)
      try await source.open()
      let stream = try await source.start()
      let chunks = UtteranceFeed.startGraceBytes / Self.live.count
      let tick = Duration.milliseconds(100)
      for _ in 0..<chunks {
        try #require(await Self.sleeping(on: clock, for: tick))
        clock.advance(by: tick)
      }
      #expect(await Self.next(source.events) == .silent)
      #expect(source.stop() == chunks * Self.live.count)
      var zeros = true
      for await chunk in stream { zeros = zeros && UtteranceFeed.isDigitalSilence(chunk) }
      #expect(zeros)
      #expect(clock.sleepingFor.isEmpty)
      _ = try await source.start()
      try #require(await Self.sleeping(on: clock, for: tick))
      source.cancelCapture()
      #expect(clock.sleepingFor.isEmpty)
      await source.close()
    }

    @Test("interruptAfter: taken, refused, given back — in that order")
    func interruptAfter() async throws {
      let (source, clock) = Self.timed(.interruptAfter(seconds: 1))
      try await source.open()
      await Self.step(clock)
      #expect(await Self.next(source.events) == .interrupted(reason: Fault.interruptionReason))
      #expect(!source.isOpen)
      // Taken for as long as the clock stands still: no wall-clock window to race.
      let failure = try #require(await Self.startFailure(source))
      #expect(CaptureFailure.reason(for: failure) == .interrupted)
      await Self.step(clock)
      #expect(await Self.next(source.events) == .interruptionEnded)
      #expect(source.isOpen)
      _ = try await source.start()
      source.deliverForTesting(Self.live)
      #expect(source.stop() == Self.live.count)
      await source.close()
    }

    @Test("runtimeErrorAfter: the session dies with its code and stays dead")
    func runtimeErrorAfter() async throws {
      let (source, clock) = Self.timed(.runtimeErrorAfter(seconds: 1))
      try await source.open()
      await Self.step(clock)
      #expect(await Self.next(source.events) == .runtimeError(code: Fault.errorCode))
      #expect(!source.isOpen)
      let failure = try #require(await Self.startFailure(source))
      #expect(CaptureFailure.reason(for: failure) == .micBusy)
      #expect(CaptureFailure.sentence(for: failure) == "The microphone stopped working. Try dictating again.")
      try await source.hold()
      #expect(!source.isOpen, "dead until the window closes")
      await source.close()
      #expect(!source.isOpen)
    }

    @Test("routeChangeAfter: the route changes and nothing else does; events keep their order")
    func routeChangeAfter() async throws {
      let (source, clock) = Self.timed(.routeChangeAfter(seconds: 1))
      try await source.open()
      // Delivered before the route timer fires: the watchdog's event lands first.
      _ = try await source.start()
      source.deliverForTesting(Self.live)
      source.deliverForTesting(Data(count: UtteranceFeed.silenceBytes))
      #expect(await Self.next(source.events) == .silent)
      await Self.step(clock)
      #expect(await Self.next(source.events) == .routeChanged(reason: Fault.routeChangeReason, input: Fault.routeInput))
      #expect(source.isOpen)
      _ = source.stop()
      _ = try await source.start()
      await source.close()
    }
  }
#endif
