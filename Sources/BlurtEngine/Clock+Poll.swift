extension Clock where Duration == Swift.Duration {
  /// Checks until `check` holds or `budget` has passed on this clock, sleeping
  /// `interval` between, and answers whether it held — the paste's frontmost
  /// wait (`KeyInjector.waitUntilFrontmost`) and a voice command's
  /// (`SystemVoiceCommandPerformer.waitForFront`). On an injected clock (as
  /// `MicLiveness`'s wait takes one) so the bound is tested on a `TestClock` —
  /// on the real one the test measured the machine (a main-actor hop on a
  /// loaded CI box took seconds), not the loop.
  ///
  /// Throws `CancellationError` when cancelled before `check` held, so a
  /// cancel and a timeout are told apart by construction: `false` only ever
  /// means the budget ran out. (It used to answer `false` to both, and every caller had
  /// to re-check for a cancel to keep it from reading as "never came
  /// frontmost".)
  @preconcurrency
  public func poll(
    for budget: Duration,
    every interval: Duration,
    until check: @Sendable () async -> Bool
  ) async throws -> Bool {
    let deadline = now.advanced(by: budget)
    while now < deadline {
      if await check() {
        return true
      }
      // Cancelled, the sleep throws at once and so does the wait: without
      // that the loop would spin on `check` (a main-actor hop) for the rest
      // of the budget.
      try await sleep(for: interval)
    }
    // One last read: the final sleep may have carried us past the deadline just
    // before the activation landed. A cancel that arrived during it (or with
    // a zero budget, before it) still ends the wait as a cancel, so `false`
    // never stands for one.
    if await check() {
      return true
    }
    try Task.checkCancellation()
    return false
  }
}
