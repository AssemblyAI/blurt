import XCTest

/// Time host edits, including individual proxy calls within a word. XCTest
/// itself waits for the keyboard to settle after lifting the finger.
@MainActor
final class KeyboardBackspaceProbe: XCTestCase {
  private func backspace(in app: XCUIApplication) -> XCUIElement {
    app.keys.matching(NSPredicate(format: "label IN %@", ["Delete", "delete", "Backspace"])).firstMatch
  }

  func testMenuCircle() {
    continueAfterFailure = false
    for face in ["light", "dark"] {
      let app = KeyboardMeasure.launch(face: face, arguments: ["-BlurtProbeText", "good mornin"])
      defer { app.terminate() }
      KeyboardMeasure.bringUpBlurt(app)
      let menu = app.buttons["Keyboard menu"].firstMatch
      let delete = backspace(in: app)
      func checkCircle(_ state: String) {
        let shot = app.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = "menu-\(face)-\(state).png"
        attachment.lifetime = .keepAlways
        add(attachment)
        // The circle fills about half the padded hit target. The glyph alone fills under 10%.
        XCTAssertGreaterThan(MicPixels.inkFraction(in: shot, frame: menu.frame), 0.3, "\(face) \(state)")
      }
      checkCircle("idle")
      app.keys["g"].firstMatch.tap()
      XCTAssertTrue(app.buttons["Keep morning"].waitForExistence(timeout: 3))
      checkCircle("typing")
      delete.tap()
      checkCircle("delete")
      delete.press(forDuration: 1)
      checkCircle("repeat")
      menu.tap()
      XCTAssertTrue(app.buttons["Close menu"].firstMatch.waitForExistence(timeout: 3))
    }
  }

  func testHold() throws {
    continueAfterFailure = false
    let samples = [
      "We will meet in the morning at the station for a long walk and a coffee. "
        + "We’re already going there, right? Yes!  The quick brown fox jumps over the lazy dog",
      "I am just here to see what happens to 1234567890 ... 🏓👩🏽‍🌾  how’s your  check-in?  Ok!!    last12345678901234567890",
    ]
    for system in [true, false] {
      let app = KeyboardMeasure.launch(
        face: "light", arguments: ["-BlurtProbePrefixes", samples.joined(separator: "|") + "|I ", "-BlurtProbeDelete"]
      )
      defer { app.terminate() }
      let field = app.textFields["probe-field"].firstMatch
      let delete = backspace(in: app)
      // Each sample creates a new first responder. iOS can restore a
      // different keyboard even when the old one stayed up until the switch.
      for text in samples {
        let marker = KeyboardMeasure.selectKeyboard(in: app, system: system)
        XCTAssertTrue(delete.waitForExistence(timeout: 4))
        XCTAssertEqual(field.value as? String, text)
        delete.press(forDuration: 6)
        let remaining = try XCTUnwrap(field.value as? String)
        print("HOLD|\(system)|\(text)|\(field.label)|\(remaining)")
        XCTAssertTrue(text.hasPrefix(remaining))
        XCTAssertLessThan(remaining.count, text.count / 2)
        XCTAssertTrue(marker.exists)
        app.buttons["probe-next"].tap()
      }
      let marker = KeyboardMeasure.selectKeyboard(in: app, system: system)
      for key in ["t", "g", "e", "space"] { app.keys[key].firstMatch.tap() }
      XCTAssertEqual(field.value as? String, "I the ")
      delete.tap()
      XCTAssertEqual(field.value as? String, "I the")
      let restore = system ? app.otherElements["tge"].firstMatch : app.buttons["Restore tge"].firstMatch
      XCTAssertTrue(restore.waitForExistence(timeout: 2))
      restore.tap()
      XCTAssertEqual(field.value as? String, "I tge")
      app.keys["space"].firstMatch.tap()
      XCTAssertEqual(field.value as? String, "I tge ")
      XCTAssertTrue(marker.exists)
    }
  }

  func testEmojiHold() {
    continueAfterFailure = false
    let text = String(repeating: "❤️", count: 20)
    let app = KeyboardMeasure.launch(face: "light", arguments: ["-BlurtProbeText", text, "-BlurtProbeDelete"])
    KeyboardMeasure.bringUpBlurt(app)
    app.descendants(matching: .any)["emoji"].firstMatch.tap()
    let delete = app.buttons["Delete"].firstMatch
    XCTAssertTrue(delete.waitForExistence(timeout: 3))
    let field = app.textFields["probe-field"].firstMatch
    delete.press(forDuration: 1.25)
    print("HOLD|emoji|\(text)|\(field.label)|\(field.value ?? "")")
    XCTAssertLessThan((field.value as? String)?.count ?? text.count, text.count - 2)
    XCTAssertTrue(app.buttons["ABC"].exists)
  }

  func testTaps() throws {
    continueAfterFailure = false
    let text = "one two three four five six seven eight nine ten 👩🏽‍🌾"
    for system in [true, false] {
      let app = KeyboardMeasure.launch(face: "light", arguments: ["-BlurtProbeText", text])
      defer { app.terminate() }
      let marker = KeyboardMeasure.selectKeyboard(in: app, system: system)
      let field = app.textFields["probe-field"].firstMatch
      let delete = backspace(in: app)
      delete.press(forDuration: 0.25)
      XCTAssertEqual(field.value as? String, String(text.dropLast()))
      delete.doubleTap()
      XCTAssertEqual(field.value as? String, String(text.dropLast(3)))
      delete.press(forDuration: 1.2)
      let remaining = try XCTUnwrap(field.value as? String)
      XCTAssertLessThan(remaining.count, text.count - 4)
      delete.tap()
      XCTAssertEqual(field.value as? String, String(remaining.dropLast()))
      XCTAssertTrue(marker.exists)
    }
  }
}
