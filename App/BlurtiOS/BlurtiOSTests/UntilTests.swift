import Foundation
import Testing

/// `until` (Ledger.swift), the poll every window and coordinator test waits on.
@Suite("until")
struct UntilTests {
  private final class Hops {
    var count = 0
  }

  /// A synchronous block on the main actor, as a model test is under the address sanitizer.
  private static func stall() {
    // wall-clock-ok: the stall itself, twice the timeout the test below polls with
    Thread.sleep(forTimeInterval: 0.6)
  }

  @Test("a main-actor stall longer than the timeout is not charged to the work queued behind it")
  func stallIsNotTheConditionsTime() async {
    let hops = Hops()
    Task { Self.stall() }
    // Five main-actor hops, as a window's opening is several: none can run until the stall ends.
    Task {
      for _ in 0..<5 {
        hops.count += 1
        await Task.yield()
      }
    }
    let held = await until(.milliseconds(300)) { hops.count == 5 }
    #expect(held)
  }

  @Test("a condition that never holds still fails once the timeout has been waited out")
  func hangStillFails() async {
    let held = await until(.milliseconds(50)) { false }
    #expect(!held)
  }
}
