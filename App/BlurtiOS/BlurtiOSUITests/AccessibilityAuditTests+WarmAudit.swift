import XCTest

extension AccessibilityAuditTests {
  /// One audit of the warm launch's screen (`warmFirstLaunch`), before any
  /// test, whose answer is never read. A simulator's first
  /// `performAccessibilityAudit` pays a start-up none after it does, and
  /// warming the launch alone didn't move it: over the 39 result bundles CI
  /// kept from Nov 25 to Dec 1, a shard's first pass took 8.1 s on average
  /// against 4.3 s for every later one, and 5 of those 39 first passes timed
  /// out (`Code=-56`) against 5 of the 936 later ones — 3 of the 5 after
  /// `warmFirstLaunch` landed (runs 46061234350, 46085310175, 46551659186).
  ///
  /// Not a retry: it runs once, every time, before any test has audited
  /// anything, and a test's own pass that times out still fails the test. A
  /// timeout here is left for the first test's pass to meet, if it lasts.
  static func warmAudit(of app: XCUIApplication) {
    try? app.performAccessibilityAudit(for: .all) { _ in true }
  }
}
