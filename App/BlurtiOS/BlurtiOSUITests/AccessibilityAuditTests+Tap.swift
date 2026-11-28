import XCTest

/// Driving the screen by touch: the one way the audits scroll.
extension AccessibilityAuditTests {
  /// Drags the page by `distance` points (negative scrolls down the page),
  /// from `start` (a fraction of the screen's height) at a slow, fixed speed,
  /// then holds still before lifting, so the list stops where the finger did
  /// instead of coasting. A fling (`swipeUp`) travels as far as the touch
  /// events' timing makes it, which a slow runner distorts: each run audited a
  /// page at a slightly different scroll position, and findings near a bar or
  /// the screen's edge came and went with it. This lands every run on the same
  /// pages.
  static func drag(_ app: XCUIApplication, by distance: CGFloat, from start: CGFloat = 0.5) {
    let finger = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: start))
    finger.press(
      forDuration: 0.05,
      thenDragTo: finger.withOffset(CGVector(dx: 0, dy: distance)),
      withVelocity: .slow,
      thenHoldForDuration: 0.3
    )
  }

  /// Whether an element labelled `label` is on screen whole: what the page
  /// `auditScrolling` stops on must show for the screen's end to have been
  /// reached. A drag that moves nothing looks the same as one past the end,
  /// so without this a drag the list didn't take ended the paging quietly,
  /// and Settings' last rows went unseen at the largest size: `ScalingCheck`
  /// then failed them as "never in full view" (runs 46076656594, 46155870417).
  static func isInFullView(_ label: String, in app: XCUIApplication) -> Bool {
    let screen = app.windows.firstMatch.frame
    let matches = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label))
    return matches.allElementsBoundByIndex.contains { screen.contains($0.frame) }
  }
}
