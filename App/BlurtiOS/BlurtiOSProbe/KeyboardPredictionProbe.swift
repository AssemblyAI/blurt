import XCTest

/// Compare both bars on the same host. Predictions depend on the device's
/// dictionary, so retain each step for comparison rather than pinning a list.
@MainActor
final class KeyboardPredictionProbe: XCTestCase {
  func testApple() { capture(system: true) }
  func testBlurt() { capture(system: false) }

  func testLongSuggestions() {
    continueAfterFailure = false
    for system in [true, false] {
      let app = KeyboardMeasure.launch(face: "light")
      defer { app.terminate() }
      let marker = KeyboardMeasure.selectKeyboard(in: app, system: system)
      let name = system ? "apple" : "blurt"
      let field = app.textFields["probe-field"].firstMatch
      KeyboardMeasure.type("congrat", after: "", in: field, app: app)
      savePrediction(app, name: "\(name)-prefix")
      KeyboardMeasure.type("ulations", after: "congrat", in: field, app: app)
      savePrediction(app, name: "\(name)-long")
      XCTAssertTrue(marker.exists)
      if !system {
        app.buttons["Keep congratulations"].firstMatch.tap()
        XCTAssertEqual(field.value as? String, "congratulations ")
      }
    }
  }

  func testShortPrefixAndSentenceStart() {
    continueAfterFailure = false
    let app = KeyboardMeasure.launch(face: "light")
    KeyboardMeasure.bringUpBlurt(app)
    let field = app.textFields["probe-field"].firstMatch
    KeyboardMeasure.type("hel", after: "", in: field, app: app)
    let completion = app.buttons["Use hello"].firstMatch
    XCTAssertTrue(completion.waitForExistence(timeout: 3))
    XCTAssertEqual(completion.frame.midX, app.frame.midX, accuracy: 1)
    save(app, name: "short-prefix")
    app.keys["space"].firstMatch.tap()
    XCTAssertEqual(field.value as? String, "hel ")
    let delete = app.keys.matching(NSPredicate(format: "label IN %@", ["Delete", "delete", "Backspace"])).firstMatch
    for _ in 0..<4 { delete.tap() }
    let starter = app.buttons["Use The"].firstMatch
    XCTAssertTrue(starter.waitForExistence(timeout: 3))
    save(app, name: "sentence-start")
    starter.tap()
    XCTAssertEqual(field.value as? String, "The ")
  }

  func testSpaceDragThenTap() throws {
    continueAfterFailure = false
    let initial = "hello world"
    let app = KeyboardMeasure.launch(face: "light", arguments: ["-BlurtProbeText", initial])
    KeyboardMeasure.bringUpBlurt(app)
    KeyboardMeasure.showLetters(app)
    let field = app.textFields["probe-field"].firstMatch
    let space = app.keys["space"].firstMatch
    let center = space.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    center.press(forDuration: 0.4, thenDragTo: center.withOffset(CGVector(dx: -64, dy: 0)))
    XCTAssertEqual(field.value as? String, initial)
    app.keys["x"].firstMatch.tap()
    let moved = try XCTUnwrap(field.value as? String)
    XCTAssertTrue(moved.contains("x"))
    XCTAssertFalse(moved.hasSuffix("x"))
    XCTAssertEqual(moved.replacingOccurrences(of: "x", with: ""), initial)
    // A deliberate tap should still type a space after a cursor drag.
    space.press(forDuration: 0.165)
    XCTAssertEqual(field.value as? String, moved.replacingOccurrences(of: "x", with: "x "))
  }

  func testSuggestionCase() throws {
    continueAfterFailure = false
    let app = KeyboardMeasure.launch(
      face: "light", arguments: ["-BlurtProbeText", "Hi.", "-BlurtProbeSentences", "-BlurtProbeTraits"]
    )
    KeyboardMeasure.bringUpBlurt(app)
    app.keys["space"].firstMatch.tap()
    // Check the case of the actual predictions, independent of their ranking.
    let predictions = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Use '"))
    XCTAssertTrue(predictions.firstMatch.waitForExistence(timeout: 3))
    let words = predictions.allElementsBoundByAccessibilityElement.map { String($0.label.dropFirst("Use ".count)) }
    XCTAssertTrue(words.allSatisfy { $0.first?.isUppercase == true })
    let word = try XCTUnwrap(words.first)
    predictions.firstMatch.tap()
    app.keys["c"].firstMatch.tap()
    XCTAssertEqual(app.textFields["probe-field"].value as? String, "Hi. \(word) c")

    let name = app.textFields["Name"]
    name.tap()
    app.keys["J"].firstMatch.tap()
    app.keys["o"].firstMatch.tap()
    app.buttons["Keep Jo"].firstMatch.tap()
    app.keys["S"].firstMatch.tap()
    XCTAssertEqual(name.value as? String, "Jo S")
  }

  func testSwitchFields() {
    continueAfterFailure = false
    for system in [true, false] {
      let app = KeyboardMeasure.launch(face: "light", arguments: ["-BlurtProbeTraits"])
      defer { app.terminate() }
      if system {
        KeyboardMeasure.bringUpSystem(app)
      } else {
        KeyboardMeasure.bringUpBlurt(app)
      }
      for label in [
        "Email", "URL", "Search", "Numbers", "Integer", "Decimal", "Social", "Name", "Code", "Phone",
        "Password", "Message", "probe-field",
      ] {
        let fields = label == "Password" ? app.secureTextFields : app.textFields
        fields[label].firstMatch.tap()
        // iOS can show its own keyboard during the extension transition.
        if !system, !["Phone", "Password", "Code"].contains(label) {
          let marker =
            ["Decimal", "Integer"].contains(label)
            ? app.descendants(matching: .any)["pad-1"].firstMatch : KeyboardMeasure.blurtMark(app)
          if !marker.waitForExistence(timeout: 4) {
            save(app, name: "missing-\(label)")
            XCTFail("Blurt is missing in \(label)")
          }
        }
        Thread.sleep(forTimeInterval: 1)
        save(app, name: "\(system ? "apple" : "blurt")-\(label)")
      }
    }
  }

  func testPredictionTaps() {
    continueAfterFailure = false
    let app = KeyboardMeasure.launch(face: "light", arguments: ["-BlurtProbeText", "Thank "])
    KeyboardMeasure.bringUpBlurt(app)
    app.keys["y"].firstMatch.tap()
    let field = app.textFields.firstMatch
    for (word, expected) in [("you", "Thank you "), ("for", "Thank you for ")] {
      let choice = app.buttons["Use " + word].firstMatch
      XCTAssertTrue(choice.waitForExistence(timeout: 3))
      choice.tap()
      XCTAssertEqual(field.value as? String, expected)
    }
    for letter in "tge" { app.keys[String(letter)].firstMatch.tap() }
    let correction = app.buttons["Use the"].firstMatch
    XCTAssertTrue(correction.waitForExistence(timeout: 3))
    // The highlight takes the middle third, even with no third suggestion.
    let left = app.buttons["Keyboard menu"].firstMatch.frame.maxX
    let right = KeyboardMeasure.blurtMark(app).frame.minX
    let slot = (right - left) / 3
    let original = app.buttons["Keep tge"].firstMatch.frame
    XCTAssertEqual(original.minX, left, accuracy: 1)
    XCTAssertEqual(original.width, slot, accuracy: 1)
    XCTAssertEqual(correction.frame.minX, original.maxX, accuracy: 1)
    XCTAssertEqual(correction.frame.width, slot, accuracy: 1)
    XCTAssertEqual(correction.frame.height, 44, accuracy: 1)
    save(app, name: "automatic-correction")
    app.keys["space"].firstMatch.tap()
    XCTAssertEqual(field.value as? String, "Thank you for the ")
    let delete = app.keys.matching(NSPredicate(format: "label IN %@", ["Delete", "delete", "Backspace"])).firstMatch
    delete.tap()
    XCTAssertEqual(field.value as? String, "Thank you for the")
    app.buttons["Restore tge"].firstMatch.tap()
    XCTAssertEqual(field.value as? String, "Thank you for tge")
  }

  func testFieldTyping() {
    continueAfterFailure = false
    let app = KeyboardMeasure.launch(face: "light", arguments: ["-BlurtProbeTraits"])
    KeyboardMeasure.bringUpBlurt(app)
    for letter in "hel" { app.keys[String(letter)].firstMatch.tap() }
    XCTAssertTrue(app.buttons["Keep hel"].waitForExistence(timeout: 2))
    let separator = Locale.current.decimalSeparator ?? "."
    for (label, keys, result) in [
      ("Email", ["a", "@", "b"], "a@b"),
      ("URL", ["a", ".", "b", "/"], "a.b/"),
      ("Search", ["c", "a", "t", "."], "cat."),
      ("Name", ["J", "o"], "Jo"),
      ("Numbers", ["7", "8"], "78"),
      ("Integer", ["1", "2", "Delete", "0"], "10"),
      ("Decimal", ["1", separator, "5"], "1" + separator + "5"),
      ("Social", ["@", "#"], "@#"),
      ("Message", ["H", "i"], "Hi"),
    ] {
      let target = app.textFields[label].firstMatch
      target.tap()
      for key in keys {
        let isPad = label == "Integer" || label == "Decimal"
        let button = isPad ? app.descendants(matching: .any)["pad-" + key].firstMatch : app.keys[key].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 2), "Missing \(key) in \(label)")
        button.tap()
      }
      XCTAssertFalse(app.buttons["Keep hel"].exists)
      XCTAssertEqual(target.value as? String, result)
    }
    app.keys["emoji"].firstMatch.tap()
    XCTAssertTrue(app.buttons["emoji-😀"].firstMatch.waitForExistence(timeout: 2))
    app.textFields["URL"].tap()
    XCTAssertTrue(app.keys["/"].firstMatch.waitForExistence(timeout: 2))
    XCTAssertTrue(KeyboardMeasure.blurtMark(app).exists)
    XCTAssertFalse(app.buttons["emoji-😀"].firstMatch.exists)
  }

  func testEmoji() {
    continueAfterFailure = false
    let app = KeyboardMeasure.launch(face: "light")
    KeyboardMeasure.bringUpBlurt(app)
    let space = app.keys["space"].firstMatch.frame
    app.descendants(matching: .any)["emoji"].firstMatch.tap()
    let smile = app.buttons["emoji-😀"].firstMatch
    XCTAssertTrue(smile.waitForExistence(timeout: 3))
    save(app, name: "emoji")
    // A grid compressed into the middle of the keyboard clips the first
    // and last rows and lifts the controls above the old space bar.
    let symbols = app.buttons["Symbols"].firstMatch
    XCTAssertGreaterThanOrEqual(symbols.frame.maxY, space.midY)
    XCTAssertGreaterThanOrEqual(smile.frame.height, symbols.frame.height * 0.85)
    smile.tap()
    XCTAssertEqual(app.textFields.firstMatch.value as? String, "😀")
    symbols.tap()
    app.buttons["Keyboard menu"].firstMatch.tap()
    app.buttons["Close menu"].firstMatch.tap()
    XCTAssertTrue(app.buttons["emoji-❤️"].firstMatch.waitForExistence(timeout: 3))
    app.buttons["emoji-❤️"].firstMatch.tap()
    XCTAssertEqual(app.textFields.firstMatch.value as? String, "😀❤️")
    // The keyboard host passes taps through transparent padding.
    let lowerEdge = CGVector(dx: 0.5, dy: 0.9)
    app.buttons["Delete"].firstMatch.coordinate(withNormalizedOffset: lowerEdge).tap()
    XCTAssertEqual(app.textFields.firstMatch.value as? String, "😀")
    let abc = app.buttons["ABC"].firstMatch
    XCTAssertEqual(abc.frame.height, symbols.frame.height, accuracy: 1)
    abc.coordinate(withNormalizedOffset: lowerEdge).tap()
    XCTAssertTrue(app.keys["a"].firstMatch.waitForExistence(timeout: 3))
    app.keys["a"].firstMatch.tap()
    XCTAssertEqual(app.textFields.firstMatch.value as? String, "😀a")
    // The system keyboard can also type the letter if the extension exited.
    XCTAssertTrue(KeyboardMeasure.blurtMark(app).exists)
  }

  private func save(_ app: XCUIApplication, name: String) {
    let shot = XCTAttachment(screenshot: app.screenshot())
    shot.name = name + ".png"
    shot.lifetime = .keepAlways
    add(shot)
  }

  private func savePrediction(_ app: XCUIApplication, name: String) {
    // Both keyboards can still be showing the previous letter's predictions after the tap.
    Thread.sleep(forTimeInterval: 0.35)
    save(app, name: name)
  }

  private func capture(system: Bool) {
    continueAfterFailure = false
    for (index, sample) in KeyboardMeasure.typingFragments.enumerated() {
      let app = KeyboardMeasure.launch(face: "light", arguments: ["-BlurtProbeText", sample.0])
      defer { app.terminate() }
      if system {
        KeyboardMeasure.bringUpSystem(app)
      } else {
        KeyboardMeasure.bringUpBlurt(app)
      }
      for (offset, letter) in sample.1.enumerated() {
        let label = letter == " " ? "space" : String(letter)
        app.keys[label].firstMatch.tap()
        savePrediction(app, name: "\(system ? "apple" : "blurt")-\(index)-\(offset)")
      }
      app.keys["space"].firstMatch.tap()
      print("TYPED|\(system)|\(sample.0 + sample.1)|\(app.textFields.firstMatch.value as? String ?? "")|")
    }
  }
}
