import XCTest

// MARK: - The letters' case, as Apple's keyboard has it

extension BlurtKeyboardFlows {
  func testAccentsNearEdges() {
    app = KeyboardMeasure.launch(face: "light")
    KeyboardMeasure.bringUpBlurt(app)
    KeyboardMeasure.showLetters(app)
    for (letter, distance) in [("a", 34), ("o", -34), ("e", -34), ("e", 64)] {
      let center = letterKey(letter).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
      center.press(forDuration: 0.65, thenDragTo: center.withOffset(CGVector(dx: distance, dy: 0)))
    }
    XCTAssertEqual(app.textFields.firstMatch.value as? String, "àòéê")
  }

  func testCapsLockAndApostrophe() {
    app = KeyboardMeasure.launch(face: "light", arguments: ["-BlurtProbeSentences"])
    KeyboardMeasure.bringUpBlurt(app)
    let shift = app.keys["Shift"].firstMatch
    let field = app.textFields.firstMatch
    XCTAssertEqual(letterKey("q").label, "Q")
    shift.doubleTap()
    letterKey("a").tap()
    letterKey("b").tap()
    XCTAssertEqual(field.value as? String, "AB")
    shift.tap()
    let space = app.keys["space"].firstMatch
    space.doubleTap()
    letterKey("i").tap()
    app.keys["123"].firstMatch.tap()
    app.keys["'"].firstMatch.tap()
    letterKey("m").tap()
    XCTAssertEqual(field.value as? String, "AB. I’m")
  }

  /// An empty field starts a sentence, so the keys come up uppercase and go
  /// lowercase after the first letter; a sentence's end brings them back up;
  /// shift lifts one letter. Auto-Capitalization is the keyboard's own rule
  /// (KeyboardKit's `isAutocapitalizationEnabled`): iOS tells no third-party
  /// keyboard what the phone's own switch says.
  func testCase() {
    prepareField(["-BlurtProbeText", "", "-BlurtProbeSentences"])
    app.launch()
    KeyboardMeasure.bringUpBlurt(app)
    KeyboardMeasure.showLetters(app)
    Thread.sleep(forTimeInterval: 1.5)
    shot("case-up")
    let field = app.textFields.firstMatch
    check(letterKey("q").label == "Q", "an empty field: the keys come up uppercase (\(letterKey("q").label))")
    letterKey("h").tap()
    check(letterKey("q").label == "q", "after the first letter the keys are lowercase (\(letterKey("q").label))")
    letterKey("i").tap()
    app.keys["space"].tap()
    check(letterKey("q").label == "q", "after a space mid-sentence, still lowercase (\(letterKey("q").label))")
    shot("case-mid")
    // A sentence's end: Apple's keys lift for the next one.
    typePeriod()
    let letters = app.keys.matching(NSPredicate(format: "label CONTAINS[c] %@ OR label == %@", "alphabetic", "ABC"))
      .firstMatch
    if letters.exists { letters.tap() }
    app.keys["space"].tap()
    check(letterKey("q").label == "Q", "after a period and a space the keys lift again (\(letterKey("q").label))")
    letterKey("o").tap()
    check(letterKey("q").label == "q", "and drop after the letter (\(letterKey("q").label))")
    // Shift: one letter up, then down.
    let shift = app.keys.matching(NSPredicate(format: "label ==[c] %@", "shift")).firstMatch
    check(shift.exists, "shift present")
    if shift.exists {
      shift.tap()
      check(letterKey("q").label == "Q", "shift lifts the keys (\(letterKey("q").label))")
      letterKey("k").tap()
      check(letterKey("q").label == "q", "one letter later they drop (\(letterKey("q").label))")
    }
    shot("case-end")
    check((field.value as? String) == "Hi . OK", "the text reads as typed (\(field.value ?? "-"))")
  }

  func testContractions() {
    app = KeyboardMeasure.launch(face: "light")
    KeyboardMeasure.bringUpBlurt(app)
    KeyboardMeasure.showLetters(app)
    for word in ["im", "sure", "we", "cant"] {
      for letter in word { letterKey(String(letter)).tap() }
      app.keys["space"].tap()
    }
    XCTAssertEqual(app.textFields.firstMatch.value as? String, "I’m sure we can’t ")
  }

  func testTypingSuggestions() {
    app = KeyboardMeasure.launch(face: "dark")
    KeyboardMeasure.bringUpBlurt(app)
    KeyboardMeasure.showLetters(app)
    let initial = micKey().frame
    checkDrawn(micKey(), "before typing")
    let firstRow = letterKey("q").frame
    for letter in ["h", "e", "l"] { letterKey(letter).tap() }
    let original = app.buttons["Keep hel"]
    XCTAssertTrue(original.waitForExistence(timeout: 3))
    XCTAssertEqual(initial.size, CGSize(width: 44, height: 44))
    XCTAssertEqual(micKey().frame, initial)
    checkDrawn(micKey(), "while typing")
    XCTAssertEqual(letterKey("q").frame, firstRow)
    shot("suggestions")
    original.tap()
    XCTAssertEqual(app.textFields.firstMatch.value as? String, "hel ")
    XCTAssertEqual(micKey().frame, initial)
    typePeriod()
    XCTAssertEqual(app.textFields.firstMatch.value as? String, "hel.")
  }

  private func typePeriod() {
    let numbers = app.keys.matching(NSPredicate(format: "label CONTAINS[c] %@ OR label == %@", "numeric", "123"))
      .firstMatch
    check(numbers.exists, "the 123 key present (\(numbers.label))")
    numbers.tap()
    let period = app.keys.matching(
      NSPredicate(format: "label == %@ OR label ==[c] %@ OR label ==[c] %@", ".", "period", "full stop")
    )
    .firstMatch
    check(
      period.waitForExistence(timeout: 2),
      "the period on the number page (\(app.keys.allElementsBoundByAccessibilityElement.map(\.label).joined(separator: " ")))"
    )
    if period.exists { period.tap() }
  }
}
