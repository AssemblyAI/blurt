import XCTest

/// Side-by-side simulator probe comparing physical touch/gesture and modifier
/// behaviors on Apple's stock iOS keyboard vs. Blurt's keyboard: flank & margin
/// taps, `123` / `Shift` slide-to-type, adjacent-key drag, drag-off cancellation,
/// Caps Lock persistence across `123` ↔ `ABC`, external clear re-capitalization,
/// closing-delimiter autocorrect, and email `.` TLD long-press.
@MainActor
final class KeyboardTouchParityProbe: XCTestCase {
  private struct Geometry {
    let q: CGRect
    let p: CGRect
    let a: CGRect
    let l: CGRect
    let e: CGRect
    let r: CGRect
    let b: CGRect
    let shift: CGRect
    let numeric: CGRect
    let delete: CGRect
    let space: CGRect
    let key5: CGRect
    let keyQuestion: CGRect
    let screenWidth: CGFloat
  }

  private struct CaseSpec {
    let name: String
    let prefix: String
    let reportPage: Bool
    let run: @MainActor (XCUIApplication, Geometry) -> Void
  }

  private static func center(_ rect: CGRect) -> CGPoint {
    CGPoint(x: rect.midX, y: rect.midY)
  }

  private static func tap(_ point: CGPoint, in app: XCUIApplication) {
    app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: point.x, dy: point.y)).tap()
  }

  private static func doubleTap(_ point: CGPoint, in app: XCUIApplication) {
    app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: point.x, dy: point.y)).doubleTap()
  }

  private static func drag(from start: CGPoint, to end: CGPoint, hold: TimeInterval, in app: XCUIApplication) {
    let origin = app.coordinate(withNormalizedOffset: .zero)
    origin.withOffset(CGVector(dx: start.x, dy: start.y))
      .press(forDuration: hold, thenDragTo: origin.withOffset(CGVector(dx: end.x, dy: end.y)))
  }

  func testTouchGestureParity() {
    continueAfterFailure = false
    let cases = touchCases()
    let apple = runCases(cases, system: true)
    let blurt = runCases(cases, system: false)
    var matches = 0
    for spec in cases {
      let a = apple[spec.name] ?? "<nil>"
      let b = blurt[spec.name] ?? "<nil>"
      if a == b {
        matches += 1
        print("TOUCH_OK|\(spec.name)|\(a.debugDescription)|")
      } else {
        print("TOUCH_DIFF|\(spec.name)|Apple=\(a.debugDescription)|Blurt=\(b.debugDescription)|")
      }
    }
    print("TOUCH_SUMMARY|matches=\(matches)/\(cases.count)|")
  }

  func testModifierAndDelimiterParity() {
    continueAfterFailure = false
    let scenarios: [KeyboardParityDriver.Scenario] = [
      KeyboardParityDriver.Scenario("punct-rparen", [.type("teh)")]),
      KeyboardParityDriver.Scenario("punct-quote", [.type("teh\"")]),
      KeyboardParityDriver.Scenario("punct-hyphen", [.type("teh-")]),
      KeyboardParityDriver.Scenario("caps-across-123", [.doubleShift, .numeric, .type("5"), .letters, .type("a")]),
      KeyboardParityDriver.Scenario("caps-exit-then-shift", [.doubleShift, .type("a"), .shift, .shift, .type("bc")]),
      KeyboardParityDriver.Scenario("clear-recap-setup", [.type("hello")]),
      KeyboardParityDriver.Scenario("clear-recap-after", [.type("w")]),
    ]
    KeyboardParityDriver.compareScenarios(scenarios, sentences: true, multiline: true)
  }

  func testEmailDotDomainLongPress() {
    continueAfterFailure = false
    let app = KeyboardMeasure.launch(face: "light", arguments: ["-BlurtProbeTraits"])
    defer { app.terminate() }
    let email = app.textFields["Email"].firstMatch
    XCTAssertTrue(email.waitForExistence(timeout: 5))
    email.tap()
    KeyboardMeasure.bringUpBlurt(app)
    let dot = app.keys["."].firstMatch
    XCTAssertTrue(dot.waitForExistence(timeout: 3))
    let start = Self.center(dot.frame)
    // On the right side of the bottom row, the TLD callout opens leftward with `.com` one pitch left of `.`.
    Self.drag(from: start, to: CGPoint(x: start.x - 58, y: start.y), hold: 0.55, in: app)
    Thread.sleep(forTimeInterval: 0.2)
    XCTAssertEqual(email.value as? String, ".com")
  }

  private func touchCases() -> [CaseSpec] {
    edgeAndModifierCases() + dragCases()
  }

  private func edgeAndModifierCases() -> [CaseSpec] {
    [
      CaseSpec(name: "flank-left-of-a", prefix: "hi ", reportPage: false) { app, g in
        Self.tap(CGPoint(x: max(2, g.a.minX - 10), y: g.a.midY), in: app)
      },
      CaseSpec(name: "flank-right-of-l", prefix: "hi ", reportPage: false) { app, g in
        Self.tap(CGPoint(x: min(g.screenWidth - 2, g.l.maxX + 10), y: g.l.midY), in: app)
      },
      CaseSpec(name: "margin-left-of-q", prefix: "hi ", reportPage: false) { app, g in
        Self.tap(CGPoint(x: 2, y: g.q.midY), in: app)
      },
      CaseSpec(name: "margin-right-of-p", prefix: "hi ", reportPage: false) { app, g in
        Self.tap(CGPoint(x: g.screenWidth - 2, y: g.p.midY), in: app)
      },
      CaseSpec(name: "caps-lock-resets-across-123", prefix: "hi ", reportPage: false) { app, g in
        Self.doubleTap(Self.center(g.shift), in: app)
        Self.tap(Self.center(g.numeric), in: app)
        Self.tap(Self.center(g.key5), in: app)
        Self.tap(Self.center(g.numeric), in: app)
        Self.tap(Self.center(g.a), in: app)
      },
    ]
  }

  private func dragCases() -> [CaseSpec] {
    [
      CaseSpec(name: "slide-123-to-5", prefix: "hi ", reportPage: true) { app, g in
        Self.drag(from: Self.center(g.numeric), to: Self.center(g.key5), hold: 0.08, in: app)
      },
      CaseSpec(name: "slide-123-to-question", prefix: "hi ", reportPage: true) { app, g in
        Self.drag(from: Self.center(g.numeric), to: Self.center(g.keyQuestion), hold: 0.08, in: app)
      },
      CaseSpec(name: "slide-shift-to-a-then-b", prefix: "hi ", reportPage: false) { app, g in
        Self.drag(from: Self.center(g.shift), to: Self.center(g.a), hold: 0.08, in: app)
        Self.tap(Self.center(g.b), in: app)
      },
      CaseSpec(name: "slide-e-to-r", prefix: "hi ", reportPage: false) { app, g in
        Self.drag(from: Self.center(g.e), to: Self.center(g.r), hold: 0.05, in: app)
      },
      CaseSpec(name: "slide-e-off-top", prefix: "hi ", reportPage: false) { app, g in
        let start = Self.center(g.e)
        Self.drag(from: start, to: CGPoint(x: start.x, y: start.y - 140), hold: 0.05, in: app)
      },
      CaseSpec(name: "backspace-slide-off", prefix: "hello world", reportPage: false) { app, g in
        Self.drag(from: Self.center(g.delete), to: Self.center(g.b), hold: 0.1, in: app)
      },
      CaseSpec(name: "space-slide-off", prefix: "hello", reportPage: false) { app, g in
        let start = Self.center(g.space)
        Self.drag(from: start, to: CGPoint(x: start.x, y: g.e.midY), hold: 0.05, in: app)
      },
      CaseSpec(name: "space-hold-drag-cursor", prefix: "hello", reportPage: false) { app, g in
        let start = Self.center(g.space)
        Self.drag(from: start, to: CGPoint(x: start.x - 30, y: start.y), hold: 0.8, in: app)
        Thread.sleep(forTimeInterval: 0.35)
        Self.tap(Self.center(g.b), in: app)
      },
    ]
  }

  private func runCases(_ cases: [CaseSpec], system: Bool) -> [String: String] {
    let args = ["-BlurtProbePrefixes", cases.map(\.prefix).joined(separator: "|")]
    let app = KeyboardMeasure.launch(face: "light", arguments: args)
    defer { app.terminate() }
    _ = KeyboardMeasure.selectKeyboard(in: app, system: system)
    KeyboardParityDriver.ensureLetters(in: app, system: system)
    let geom = measureGeometry(in: app, system: system)
    let field = app.textFields["probe-field"].firstMatch
    let nextButton = app.buttons["probe-next"].firstMatch
    var results: [String: String] = [:]
    for (index, spec) in cases.enumerated() {
      if index > 0 { nextButton.tap() }
      KeyboardParityDriver.ensureLetters(in: app, system: system)
      Thread.sleep(forTimeInterval: 0.1)
      spec.run(app, geom)
      Thread.sleep(forTimeInterval: 0.2)
      var value = (field.value as? String) ?? ""
      if spec.reportPage {
        let onLetters = app.keys.matching(NSPredicate(format: "label ==[c] 'q'")).firstMatch.exists
        value += " [page=\(onLetters ? "ABC" : "123")]"
      }
      results[spec.name] = value
    }
    return results
  }

  private func measureGeometry(in app: XCUIApplication, system: Bool) -> Geometry {
    let q = keyFrame("q", in: app)
    let p = keyFrame("p", in: app)
    let a = keyFrame("a", in: app)
    let l = keyFrame("l", in: app)
    let e = keyFrame("e", in: app)
    let r = keyFrame("r", in: app)
    let b = keyFrame("b", in: app)
    let shift = shiftFrame(in: app, system: system)
    let numeric = numericFrame(in: app, system: system)
    let delete = deleteFrame(in: app)
    let space = app.keys["space"].firstMatch.frame
    Self.tap(Self.center(numeric), in: app)
    Thread.sleep(forTimeInterval: 0.2)
    let key5 = app.keys["5"].firstMatch.frame
    let qMark = app.keys.matching(NSPredicate(format: "label == '?' OR label ==[c] 'question mark'")).firstMatch.frame
    let abcKey = system ? app.keys["more"].firstMatch : app.keys["ABC"].firstMatch
    if abcKey.exists { abcKey.tap() } else { Self.tap(Self.center(numeric), in: app) }
    Thread.sleep(forTimeInterval: 0.2)
    return Geometry(
      q: q,
      p: p,
      a: a,
      l: l,
      e: e,
      r: r,
      b: b,
      shift: shift,
      numeric: numeric,
      delete: delete,
      space: space,
      key5: key5,
      keyQuestion: qMark,
      screenWidth: app.frame.width
    )
  }

  private func keyFrame(_ letter: String, in app: XCUIApplication) -> CGRect {
    app.keys.matching(NSPredicate(format: "label ==[c] %@", letter)).firstMatch.frame
  }

  private func shiftFrame(in app: XCUIApplication, system: Bool) -> CGRect {
    if system {
      let btn = app.buttons["shift"].firstMatch
      if btn.exists {
        return btn.frame
      }
      return app.keys["shift"].firstMatch.frame
    }
    return app.keys["Shift"].firstMatch.frame
  }

  private func numericFrame(in app: XCUIApplication, system: Bool) -> CGRect {
    if system {
      let more = app.keys["more"].firstMatch
      if more.exists {
        return more.frame
      }
      return app.keys["numbers"].firstMatch.frame
    }
    return app.keys["123"].firstMatch.frame
  }

  private func deleteFrame(in app: XCUIApplication) -> CGRect {
    app.keys.matching(NSPredicate(format: "label ==[c] 'delete' OR label ==[c] 'backspace'")).firstMatch.frame
  }
}

extension KeyboardTouchParityProbe {
  func testAutoShiftSlideAndDiacriticCancel() {
    continueAfterFailure = false
    for system in [true, false] {
      let app = KeyboardMeasure.launch(face: "light", arguments: ["-BlurtProbeText", "", "-BlurtProbeSentences"])
      defer { app.terminate() }
      _ = KeyboardMeasure.selectKeyboard(in: app, system: system)
      KeyboardParityDriver.ensureLetters(in: app, system: system)
      let shift = shiftFrame(in: app, system: system)
      let a = keyFrame("a", in: app)
      Self.drag(from: Self.center(shift), to: Self.center(a), hold: 0.08, in: app)
      Thread.sleep(forTimeInterval: 0.2)
      let field = app.textFields["probe-field"].firstMatch
      XCTAssertEqual(field.value as? String, "A", "\(system ? "Apple" : "Blurt") shift-slide when auto-shifted")
    }
    for system in [true, false] {
      let app = KeyboardMeasure.launch(face: "light", arguments: ["-BlurtProbeText", "hi "])
      defer { app.terminate() }
      _ = KeyboardMeasure.selectKeyboard(in: app, system: system)
      KeyboardParityDriver.ensureLetters(in: app, system: system)
      let e = keyFrame("e", in: app)
      Self.drag(from: Self.center(e), to: CGPoint(x: e.midX, y: app.frame.maxY - 10), hold: 0.65, in: app)
      Thread.sleep(forTimeInterval: 0.2)
      let field = app.textFields["probe-field"].firstMatch
      XCTAssertEqual(field.value as? String, "hi ", "\(system ? "Apple" : "Blurt") diacritic drag-cancel")
    }
  }
}
