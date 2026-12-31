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

  func testTouchGestureParity() {
    continueAfterFailure = false
    let cases = touchCases()
    let apple = runCases(cases, system: true)
    let blurt = runCases(cases, system: false)
    KeyboardMeasure.reportComparison(prefix: "TOUCH", names: cases.map(\.name), apple: apple, blurt: blurt)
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
    app.drag(from: start, to: CGPoint(x: start.x - 58, y: start.y), hold: 0.55)
    Thread.sleep(forTimeInterval: 0.2)
    XCTAssertEqual(email.value as? String, ".com")
  }

  private func touchCases() -> [CaseSpec] {
    edgeAndModifierCases() + dragCases()
  }

  private func edgeAndModifierCases() -> [CaseSpec] {
    [
      CaseSpec(name: "flank-left-of-a", prefix: "hi ", reportPage: false) { app, g in
        app.tap(point: CGPoint(x: max(2, g.a.minX - 10), y: g.a.midY))
      },
      CaseSpec(name: "flank-right-of-l", prefix: "hi ", reportPage: false) { app, g in
        app.tap(point: CGPoint(x: min(g.screenWidth - 2, g.l.maxX + 10), y: g.l.midY))
      },
      CaseSpec(name: "margin-left-of-q", prefix: "hi ", reportPage: false) { app, g in
        app.tap(point: CGPoint(x: 2, y: g.q.midY))
      },
      CaseSpec(name: "margin-right-of-p", prefix: "hi ", reportPage: false) { app, g in
        app.tap(point: CGPoint(x: g.screenWidth - 2, y: g.p.midY))
      },
      CaseSpec(name: "caps-lock-resets-across-123", prefix: "hi ", reportPage: false) { app, g in
        app.doubleTap(point: Self.center(g.shift))
        app.tap(point: Self.center(g.numeric))
        app.tap(point: Self.center(g.key5))
        app.tap(point: Self.center(g.numeric))
        app.tap(point: Self.center(g.a))
      },
    ]
  }

  private func dragCases() -> [CaseSpec] {
    [
      CaseSpec(name: "slide-123-to-5", prefix: "hi ", reportPage: true) { app, g in
        app.drag(from: Self.center(g.numeric), to: Self.center(g.key5), hold: 0.08)
      },
      CaseSpec(name: "slide-123-to-question", prefix: "hi ", reportPage: true) { app, g in
        app.drag(from: Self.center(g.numeric), to: Self.center(g.keyQuestion), hold: 0.08)
      },
      CaseSpec(name: "slide-shift-to-a-then-b", prefix: "hi ", reportPage: false) { app, g in
        app.drag(from: Self.center(g.shift), to: Self.center(g.a), hold: 0.08)
        app.tap(point: Self.center(g.b))
      },
      CaseSpec(name: "slide-e-to-r", prefix: "hi ", reportPage: false) { app, g in
        app.drag(from: Self.center(g.e), to: Self.center(g.r), hold: 0.05)
      },
      CaseSpec(name: "slide-e-off-top", prefix: "hi ", reportPage: false) { app, g in
        let start = Self.center(g.e)
        app.drag(from: start, to: CGPoint(x: start.x, y: start.y - 140), hold: 0.05)
      },
      CaseSpec(name: "backspace-slide-off", prefix: "hello world", reportPage: false) { app, g in
        app.drag(from: Self.center(g.delete), to: Self.center(g.b), hold: 0.1)
      },
      CaseSpec(name: "space-slide-off", prefix: "hello", reportPage: false) { app, g in
        let start = Self.center(g.space)
        app.drag(from: start, to: CGPoint(x: start.x, y: g.e.midY), hold: 0.05)
      },
      CaseSpec(name: "space-hold-drag-cursor", prefix: "hello", reportPage: false) { app, g in
        let start = Self.center(g.space)
        app.drag(from: start, to: CGPoint(x: start.x - 30, y: start.y), hold: 0.8)
        Thread.sleep(forTimeInterval: 0.35)
        app.tap(point: Self.center(g.b))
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
        value += " [page=\(app.isOnLetters ? "ABC" : "123")]"
      }
      results[spec.name] = value
    }
    return results
  }

  private func measureGeometry(in app: XCUIApplication, system: Bool) -> Geometry {
    let q = app.letterKey("q").frame
    let p = app.letterKey("p").frame
    let a = app.letterKey("a").frame
    let l = app.letterKey("l").frame
    let e = app.letterKey("e").frame
    let r = app.letterKey("r").frame
    let b = app.letterKey("b").frame
    let shift = app.shiftKey(system: system).frame
    let numeric = app.numericKey(system: system).frame
    let delete = app.deleteKey.frame
    let space = app.keys["space"].firstMatch.frame
    app.tap(point: Self.center(numeric))
    Thread.sleep(forTimeInterval: 0.2)
    let key5 = app.keys["5"].firstMatch.frame
    let qMark = app.keys.matching(NSPredicate(format: "label == '?' OR label ==[c] 'question mark'")).firstMatch.frame
    let abcKey = system ? app.keys["more"].firstMatch : app.keys["ABC"].firstMatch
    if abcKey.exists { abcKey.tap() } else { app.tap(point: Self.center(numeric)) }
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
}

extension KeyboardTouchParityProbe {
  func testAutoShiftSlideAndDiacriticCancel() {
    continueAfterFailure = false
    for system in [true, false] {
      let app = KeyboardMeasure.launch(face: "light", arguments: ["-BlurtProbeText", "", "-BlurtProbeSentences"])
      defer { app.terminate() }
      _ = KeyboardMeasure.selectKeyboard(in: app, system: system)
      KeyboardParityDriver.ensureLetters(in: app, system: system)
      let shift = app.shiftKey(system: system).frame
      let a = app.letterKey("a").frame
      app.drag(from: Self.center(shift), to: Self.center(a), hold: 0.08)
      Thread.sleep(forTimeInterval: 0.2)
      let field = app.textFields["probe-field"].firstMatch
      XCTAssertEqual(field.value as? String, "A", "\(system ? "Apple" : "Blurt") shift-slide when auto-shifted")
    }
    for system in [true, false] {
      let app = KeyboardMeasure.launch(face: "light", arguments: ["-BlurtProbeText", "hi "])
      defer { app.terminate() }
      _ = KeyboardMeasure.selectKeyboard(in: app, system: system)
      KeyboardParityDriver.ensureLetters(in: app, system: system)
      let e = app.letterKey("e").frame
      app.drag(from: Self.center(e), to: CGPoint(x: e.midX, y: app.frame.maxY - 10), hold: 0.65)
      Thread.sleep(forTimeInterval: 0.2)
      let field = app.textFields["probe-field"].firstMatch
      XCTAssertEqual(field.value as? String, "hi ", "\(system ? "Apple" : "Blurt") diacritic drag-cancel")
    }
  }
}
