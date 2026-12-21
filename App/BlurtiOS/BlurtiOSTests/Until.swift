/// Bound the wait for an asynchronous result without delaying a passing test.
/// Cap each tick's charge because a busy main actor can delay both the poll
/// and the work it awaits, especially under sanitizers.
@MainActor
func until(_ timeout: Duration = .seconds(30), _ condition: () -> Bool) async -> Bool {
  let tick = Duration.milliseconds(10)
  let stallCharge = tick * 10
  var waited = Duration.zero
  while waited < timeout {
    if condition() {
      return true
    }
    let asleep = ContinuousClock.now
    // wall-clock-ok: the poll's own tick; the loop is bounded only against a hang
    try? await Task.sleep(for: tick)
    waited += min(asleep.duration(to: .now), stallCharge)
  }
  return condition()
}
