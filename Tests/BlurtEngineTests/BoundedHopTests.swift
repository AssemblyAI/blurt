import Dispatch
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
    hop.expiry.fire()
    #expect(await hop.run() == nil)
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

  @Test("a task cancelled before the hop never waits on the work")
  func cancelledBeforeTheHop() async {
    let hop = BlockedHop()
    let gate = Signal()
    let waiting = Task {
      await gate.wait()
      return await hop.run()
    }
    waiting.cancel()
    #expect(await waiting.value == nil)
    #expect(await hop.finishWork() == BlockedHop.value)
  }
}
