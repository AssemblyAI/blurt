import Dispatch
import Synchronization
import Testing

@testable import BlurtEngine

/// `BoundedHop`'s race: whichever of the work, the expiry and a cancel comes
/// first ends the caller's wait, and work that loses hands its value to
/// `abandoned` when it does finish.
///
/// The blocked work parks on a semaphore on its own `DispatchQueue` thread, never
/// on the cooperative pool, and the expiry is a signal the test fires, so nothing
/// here waits on the wall clock.
@Suite("BoundedHop", .timeLimit(.minutes(1)))
struct BoundedHopTests {
  private final class Flag: Sendable {
    private let value = Atomic(false)

    var isSet: Bool { value.load(ordering: .acquiring) }

    func set() { value.store(true, ordering: .releasing) }
  }

  /// A one-shot the test fires and async code waits on. Fired first, the wait
  /// returns at once; never fired, it returns when its task is cancelled.
  private struct Signal: Sendable {
    private let stream: AsyncStream<Void>
    private let continuation: AsyncStream<Void>.Continuation

    init() {
      (stream, continuation) = AsyncStream.makeStream(of: Void.self)
    }

    func fire() {
      continuation.yield()
    }

    func wait() async {
      for await _ in stream {
        return
      }
    }
  }

  /// One hop whose work blocks until `release` and then answers `value`.
  private struct BlockedHop: Sendable {
    static let value = 7

    let started = Signal()
    let expiry = Signal()
    private let queue = DispatchQueue(label: "BoundedHopTests")
    private let release = DispatchSemaphore(value: 0)
    private let late: AsyncStream<Int>
    private let lateValues: AsyncStream<Int>.Continuation

    init() {
      (late, lateValues) = AsyncStream.makeStream(of: Int.self)
    }

    func run() async -> Int? {
      await BoundedHop.run(on: queue, until: expiry.wait) { [lateValues] value in
        lateValues.yield(value)
      } _: { [started, release] in
        started.fire()
        release.wait()
        return Self.value
      }
    }

    /// Lets the blocked work return, and answers what `abandoned` was given.
    func finishWork() async -> Int? {
      release.signal()
      return await late.first { _ in true }
    }
  }

  @Test("work that finishes first answers its value")
  func workWins() async {
    let never = Signal()
    let value = await BoundedHop.run(on: DispatchQueue(label: "BoundedHopTests.work"), until: never.wait) { (_: Int) in
      Issue.record("work that won was reported as abandoned")
    } _: {
      BlockedHop.value
    }
    #expect(value == BlockedHop.value)
  }

  @Test("the expiry ends the wait, and the late value goes to abandoned")
  func expiryWins() async {
    let hop = BlockedHop()
    let waiting = Task { await hop.run() }
    // Expiring before the work starts would skip it, and leave no late value.
    await hop.started.wait()
    hop.expiry.fire()
    #expect(await waiting.value == nil)
    #expect(await hop.finishWork() == BlockedHop.value)
  }

  @Test("a cancel ends the wait while the work is still blocked")
  func cancelWins() async {
    let hop = BlockedHop()
    let waiting = Task { await hop.run() }
    await hop.started.wait()
    waiting.cancel()
    #expect(await waiting.value == nil)
    #expect(await hop.finishWork() == BlockedHop.value)
  }

  @Test("a task cancelled before the hop never runs work or leaks its deadline")
  func cancelledBeforeTheHop() async {
    let queue = DispatchQueue(label: "BoundedHopTests.cancelledBefore")
    let gate = Signal()
    let workStarted = Flag()
    let waiting = Task { () -> Int? in
      await gate.wait()
      return await BoundedHop.run(
        on: queue,
        until: gate.wait,
        abandoned: { (_: Int) in
          Issue.record("skipped work must not invoke abandoned")
        },
        {
          workStarted.set()
          return BlockedHop.value
        }
      )
    }
    waiting.cancel()
    #expect(await waiting.value == nil)
    await withCheckedContinuation { (drained: CheckedContinuation<Void, Never>) in
      queue.async { drained.resume() }
    }
    #expect(!workStarted.isSet)
  }

  @Test("cancelling while queued behind blocking work skips work and cancels expiry")
  func cancelledWhileQueuedSkipsWork() async {
    let queue = DispatchQueue(label: "BoundedHopTests.queuedCancel")
    let blocker = DispatchSemaphore(value: 0)
    let blockerStarted = Signal()
    queue.async {
      blockerStarted.fire()
      blocker.wait()
    }
    await blockerStarted.wait()

    let expiryCancelled = Signal()
    let clock = TestClock()
    let workStarted = Flag()
    let queued = Task {
      await BoundedHop.run(
        on: queue,
        until: {
          do {
            try await clock.sleep(for: .seconds(60))
          } catch {
            expiryCancelled.fire()
          }
        },
        abandoned: { (_: Int) in
          Issue.record("skipped work must not invoke abandoned")
        },
        {
          workStarted.set()
          return BlockedHop.value
        }
      )
    }
    await clock.waitUntilSleeping(for: .seconds(60))
    queued.cancel()
    #expect(await queued.value == nil)
    await expiryCancelled.wait()
    blocker.signal()
    await withCheckedContinuation { (drained: CheckedContinuation<Void, Never>) in
      queue.async { drained.resume() }
    }
    #expect(!workStarted.isSet)
  }
}
