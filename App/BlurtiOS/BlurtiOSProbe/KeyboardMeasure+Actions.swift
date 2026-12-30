import XCTest

@MainActor
extension XCTestCase {
  /// Attaches `screenshot` to the test result with `.keepAlways` lifetime.
  func attachScreenshot(_ screenshot: XCUIScreenshot, name: String) {
    let attachment = XCTAttachment(screenshot: screenshot)
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }

  /// Captures `app`'s current screen and attaches it with `.keepAlways` lifetime.
  func attachScreenshot(of app: XCUIApplication, name: String) {
    attachScreenshot(app.screenshot(), name: name)
  }
}

@MainActor
extension XCUIApplication {
  /// Whether the alphabetic page is currently visible.
  var isOnLetters: Bool {
    letterKey("q").exists
  }

  /// The Delete / Backspace key on either keyboard.
  var deleteKey: XCUIElement {
    keys.matching(NSPredicate(format: "label ==[c] 'delete' OR label ==[c] 'backspace'")).firstMatch
  }

  /// Taps `point` in app-window coordinates.
  func tap(point: CGPoint) {
    coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: point.x, dy: point.y)).tap()
  }

  /// Double-taps `point` in app-window coordinates.
  func doubleTap(point: CGPoint) {
    coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: point.x, dy: point.y)).doubleTap()
  }

  /// Presses at `start` for `hold` seconds, then drags to `end` in app-window coordinates.
  func drag(from start: CGPoint, to end: CGPoint, hold: TimeInterval) {
    let origin = coordinate(withNormalizedOffset: .zero)
    origin.withOffset(CGVector(dx: start.x, dy: start.y))
      .press(forDuration: hold, thenDragTo: origin.withOffset(CGVector(dx: end.x, dy: end.y)))
  }

  /// A letter key matched case-insensitively.
  func letterKey(_ letter: String) -> XCUIElement {
    keys.matching(NSPredicate(format: "label ==[c] %@", letter)).firstMatch
  }

  /// The Shift key on Apple's system keyboard or Blurt's keyboard.
  func shiftKey(system: Bool) -> XCUIElement {
    guard system else {
      return keys["Shift"].firstMatch
    }
    let btn = buttons["shift"].firstMatch
    return btn.exists ? btn : keys["shift"].firstMatch
  }

  /// The numeric-page switch key (`more`/`numbers` on Apple, `123` on Blurt).
  func numericKey(system: Bool) -> XCUIElement {
    guard system else {
      return keys["123"].firstMatch
    }
    let more = keys["more"].firstMatch
    return more.exists ? more : keys["numbers"].firstMatch
  }
}

extension KeyboardMeasure {
  /// Host chrome buttons that sit below custom keyboards and must be excluded from Blurt key snapshots.
  static let hostBarNames = ["Next keyboard", "dictation", "Dictate"]

  /// Collects Blurt keyboard accessibility elements in the bottom half of the window, excluding host-bar controls.
  static func blurtKeyboardElements(in app: XCUIApplication, includeButtons: Bool) -> [XCUIElement] {
    let window = app.windows.firstMatch.frame
    func inRegion(_ element: XCUIElement) -> Bool {
      let frame = element.frame
      let name = element.identifier.isEmpty ? element.label : element.identifier
      return frame.minY > window.midY && frame.width > 0 && !hostBarNames.contains(name)
    }
    let keys = app.keys.allElementsBoundByAccessibilityElement.filter(inRegion)
    guard includeButtons else {
      return keys
    }
    return keys + app.buttons.allElementsBoundByAccessibilityElement.filter(inRegion)
  }

  /// Builds a first-seen frame dictionary keyed by identifier (falling back to label).
  static func elementFrames(_ elements: [XCUIElement]) -> [String: CGRect] {
    var frames: [String: CGRect] = [:]
    for element in elements {
      let name = element.identifier.isEmpty ? element.label : element.identifier
      if !name.isEmpty, frames[name] == nil {
        frames[name] = element.frame
      }
    }
    return frames
  }

  /// Prints a standardized Apple-vs-Blurt comparison report (`<PREFIX>_OK`, `<PREFIX>_DIFF`, `<PREFIX>_SUMMARY`).
  static func reportComparison(
    prefix: String,
    names: [String],
    apple: [String: String],
    blurt: [String: String],
    debugValue: Bool = true,
    includeDiffCount: Bool = false
  ) {
    var matches = 0
    var diffs = 0
    for name in names {
      let a = apple[name] ?? "<nil>"
      let b = blurt[name] ?? "<nil>"
      if a == b {
        matches += 1
        let rendered = debugValue ? a.debugDescription : a
        print("\(prefix)_OK|\(name)|\(rendered)|")
      } else {
        diffs += 1
        print("\(prefix)_DIFF|\(name)|Apple=\(a.debugDescription)|Blurt=\(b.debugDescription)|")
      }
    }
    if includeDiffCount {
      print("\(prefix)_SUMMARY|matches=\(matches)/\(names.count)|diffs=\(diffs)|")
    } else {
      print("\(prefix)_SUMMARY|matches=\(matches)/\(names.count)|")
    }
  }
}
