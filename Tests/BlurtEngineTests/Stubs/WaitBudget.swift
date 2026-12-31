/// How long `waitUntil` may keep polling. On a loaded CI runner the whole
/// parallel run can stall, holding up both the poll and the work it waits for:
/// 31 s under the thread sanitizer once, which spent a 30 s deadline on a
/// single tick. So a tick is charged for at most `stallCharge`, however late it
/// wakes, and the work gets its turns once the stall is over.
struct WaitBudget {
  static let poll = Duration.milliseconds(5)
  static let stallCharge = poll * 10

  private var remaining: Duration

  var isSpent: Bool { remaining <= .zero }

  init(_ timeout: Duration) {
    remaining = timeout
  }

  mutating func charge(_ elapsed: Duration) {
    remaining -= min(elapsed, Self.stallCharge)
  }

  nonisolated(nonsending) mutating func tick() async throws {
    let asleep = ContinuousClock.now
    // wall-clock-ok: the poll's own tick; the loop is bounded only against a hang
    try await Task.sleep(for: Self.poll)
    charge(asleep.duration(to: .now))
  }
}
