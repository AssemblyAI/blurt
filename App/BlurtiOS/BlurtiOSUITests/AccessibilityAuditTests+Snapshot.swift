import XCTest

extension AccessibilityAuditTests {
  /// Launches the app once, before the class's first test, and waits until
  /// its screen holds still: the runner installs the app afresh at the start
  /// of the run (~20 s on CI), and the first launch after that is the cold
  /// one. The shard's first test bore both — the accessibility audit timed
  /// out reading that launch's screen (`testSetupWithKey`, run 46055375031),
  /// and a tap went in before the app took touches (`testConsent`). Bounded:
  /// a screen that never holds still is left to the tests to report.
  static func warmFirstLaunch() {
    let app = XCUIApplication()
    app.launchArguments = ["-BlurtUITestKey", "-SetupFinished", "YES"]
    app.launch()
    var last = page(of: app).texts
    for _ in 0..<60 {
      Thread.sleep(forTimeInterval: 0.5)  // wall-clock-ok: a UI test: the app under test runs on real time
      let now = page(of: app).texts
      if !now.isEmpty, now == last {
        break
      }
      last = now
    }
    // And the simulator's first audit, which the launch alone didn't warm.
    warmAudit(of: app)
    app.terminate()
    // And the first test's cycle, which that audit didn't warm either.
    warmRelaunch()
  }

  /// The page once it holds still, and its texts on screen and where they
  /// are: unchanged by a drag once the page is at its end. (Not just the
  /// first text: that is a navigation bar's title on a pushed screen, which
  /// never moves.)
  ///
  /// Past the bounce a drag past the end sets off: snapshot until two in a
  /// row agree, rather than after a fixed pause. A slow runner (CI's takes
  /// half as long again as a Mac) can still be settling the last page after
  /// 0.6 s, and an audit of rows in motion reads their Dynamic Type wrong.
  static func settledPage(of app: XCUIApplication) -> (texts: String, tree: XCUIElementSnapshot?) {
    var last = page(of: app)
    for _ in 0..<20 {
      Thread.sleep(forTimeInterval: 0.3)  // wall-clock-ok: a UI test: the app under test runs on real time
      let current = page(of: app)
      if current.texts == last.texts {
        return current
      }
      last = current
    }
    return last
  }

  /// One snapshot of `app`, and its texts on screen and where they are.
  private static func page(of app: XCUIApplication) -> (texts: String, tree: XCUIElementSnapshot?) {
    guard let root = try? app.snapshot() else {
      return ("", nil)
    }
    let screen = root.frame
    var texts: [String] = []
    var pending = [root]
    while let node = pending.popLast() {
      if node.elementType == .staticText, screen.intersects(node.frame) {
        texts.append("\(node.label)@\(Int(node.frame.minY))")
      }
      pending += node.children
    }
    return (texts.joined(separator: "|"), root)
  }
}
