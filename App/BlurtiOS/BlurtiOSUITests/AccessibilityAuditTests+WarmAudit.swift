import Foundation
import XCTest

extension AccessibilityAuditTests {
  /// Comfortably above a settled pass (4.3 s on average on CI), well under a
  /// first one (8.1 s): a warm pass this quick means the simulator has
  /// settled.
  private static let settledPass = Duration.seconds(6)

  /// Enough for the slow start CI shows, short enough that a simulator that
  /// never settles costs the shard a minute or two rather than its run.
  private static let maxWarmPasses = 6

  /// Audits the warm launch's screen (`warmFirstLaunch`) until the simulator
  /// answers an audit at its settled speed, before any test, never reading
  /// what the passes raise. A fresh simulator's early audits are slow: over
  /// the 39 result bundles CI kept from Nov 25 to Dec 1, a shard's first pass
  /// took 8.1 s on average against 4.3 s for every later one, and 5 of those
  /// 39 first passes timed out (`Code=-56`) against 5 of the 936 later ones.
  ///
  /// One warm pass (#487) was not enough. Every `Code=-56` on record is the
  /// shard's first test — `testConsent` in shard a, `testSetupWithKey` in
  /// shard b (runs 46055375031, 46061234350, 46551659186, 46678242629) — the
  /// last after that one pass, whose own outcome nobody saw: it could time
  /// out, or finish slowly, and leave the first test as cold as before. So
  /// this keeps auditing until a pass completes within `settledPass`, bounded
  /// by `maxWarmPasses`, and prints each pass's time to the test log so the
  /// next timeout says how warm the simulator was.
  ///
  /// Not a retry: no test's pass is run again, nothing here is ever an
  /// answer, and a test's own pass that times out still fails the test. A
  /// simulator that never settles within the bound is left for the first
  /// test's pass to meet.
  static func warmAudit(of app: XCUIApplication) {
    // wall-clock-ok: measures how long the simulator takes to answer an audit; nothing waits on it
    let clock = ContinuousClock()
    for pass in 1...maxWarmPasses {
      var completed = true
      let took = clock.measure {
        do {
          try app.performAccessibilityAudit(for: .all) { _ in true }
        } catch {
          completed = false
        }
      }
      let outcome = completed ? "completed" : "did not complete"
      let seconds = took.formatted(.units(fractionalPart: .show(length: 1)))
      print("warm audit \(pass)/\(maxWarmPasses): \(outcome) in \(seconds)")
      if completed, took <= settledPass {
        return
      }
    }
  }

  /// One test's cycle, run before any test and never read: terminate, launch
  /// again the way `launch` does (the microphone reset, consent not given),
  /// wait for the page to hold still, audit it once. The warm passes above
  /// don't stand in for it: over the 26 shards CI ran from Dec 3 to 4, the
  /// three slowest first passes of a test (10.4 s, 15.1 s timed out — PR
  /// #542's run 47251698576 — and 20.2 s, against 2–5 s for the rest) all
  /// came on the shard's first test, each after the warm-up had already
  /// settled at 2.8–4.4 s. So this pays the first cycle itself and prints
  /// each step's time, so the next slow cycle says which step was slow.
  ///
  /// Not a retry, as with the warm passes: no test's pass is run here, and
  /// the audit's outcome is printed, never an answer.
  static func warmRelaunch() {
    // wall-clock-ok: measures how long each step takes; nothing waits on it
    let clock = ContinuousClock()
    let app = XCUIApplication()
    let start = clock.now
    app.resetAuthorizationStatus(for: .microphone)
    app.launchArguments = ["-BlurtUITestKey", "-SetupFinished", "YES", "-AIConsentVersion", "0"]
    app.launch()
    let launched = clock.now
    _ = settledPage(of: app)
    let settled = clock.now
    var completed = true
    do {
      try app.performAccessibilityAudit(for: .all) { _ in true }
    } catch {
      completed = false
    }
    print(
      "warm audit (relaunch): launch \(seconds(launched - start)), settled \(seconds(settled - launched)),"
        + " audit \(completed ? "completed" : "did not complete") in \(seconds(clock.now - settled))"
    )
    app.terminate()
  }
}
