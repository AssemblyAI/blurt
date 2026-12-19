import XCTest

/// Exercise the first-run path with an in-memory credential and isolated consent.
@MainActor
final class SetupProbe: XCTestCase {
  private let app = XCUIApplication()

  private var permissionsComplete: Bool {
    ["Microphone Access", "Blurt Keyboard", "Full Access"].allSatisfy { title in
      app.staticTexts[title].value as? String == "Complete"
    }
  }

  func testEditingRejectedKeyClearsWarning() {
    app.launchArguments = ["-BlurtNoKey"]
    app.launch()
    app.buttons["Use an API Key"].tap()
    let field = app.secureTextFields.firstMatch
    field.tap()
    field.typeText("incorrect")
    let connect = app.buttons["Connect"]
    connect.tap()
    let warning = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'didn’t accept this API key'"))
      .firstMatch
    XCTAssertTrue(warning.waitForExistence(timeout: 5))
    field.tap()
    field.typeText("x")
    XCTAssertTrue(warning.waitForNonExistence(timeout: 3))
    XCTAssertTrue(connect.isEnabled)
  }

  private func connect() {
    let useKey = app.buttons["Use an API Key"]
    XCTAssertTrue(useKey.waitForExistence(timeout: 5))
    useKey.tap()
    let field = app.secureTextFields.firstMatch
    field.tap()
    field.typeText("uitest-key")
    app.buttons["Connect"].tap()
    XCTAssertTrue(app.buttons["Review Dictation Privacy"].waitForExistence(timeout: 5))
    XCTAssertEqual(app.staticTexts["Dictation Privacy"].value as? String, "Not set up")
  }

  /// Finish Later must leave the microphone off even with consent and an
  /// already granted mic permission when the keyboard is missing.
  func testFinishLaterKeepsSessionOff() throws {
    app.launchArguments = ["-BlurtNoKey"]
    app.launch()
    connect()
    try XCTSkipIf(permissionsComplete, "Finish Later requires an incomplete setup.")
    app.buttons["Review Dictation Privacy"].tap()
    app.buttons["Allow"].tap()
    app.buttons["Finish Later"].tap()
    let session = app.switches["Dictation session"]
    XCTAssertTrue(session.waitForExistence(timeout: 5))
    XCTAssertFalse(session.isEnabled)
    XCTAssertEqual(session.value as? String, "0")
  }

  func testPrivacyAndReset() {
    app.launchArguments = ["-BlurtNoKey", "-SessionTurnedOff", "YES"]
    app.launch()
    connect()
    let review = app.buttons["Review Dictation Privacy"]
    review.tap()
    app.buttons["Not Now"].tap()
    XCTAssertTrue(review.waitForExistence(timeout: 5))
    app.buttons["Finish Later"].tap()
    let privacyHint = app.staticTexts["Review what Blurt sends to AssemblyAI before you dictate."]
    XCTAssertTrue(privacyHint.waitForExistence(timeout: 5))
    app.buttons["Settings"].tap()
    review.tap()
    app.buttons["Allow"].tap()
    XCTAssertTrue(review.waitForNonExistence(timeout: 5))
    let reset = app.buttons["Reset Setup…"]
    for _ in 0..<4 where !reset.exists || !reset.isHittable { app.swipeUp() }
    reset.tap()
    let confirmation = app.alerts["Reset setup?"]
    let notice = NSPredicate(
      format: "label CONTAINS %@", "All saved dictations and voice notes will stay in your Library."
    )
    XCTAssertTrue(confirmation.staticTexts.matching(notice).firstMatch.waitForExistence(timeout: 5))
    confirmation.buttons["Cancel"].tap()
    XCTAssertTrue(reset.waitForExistence(timeout: 5))
    reset.tap()
    confirmation.buttons["Reset Setup"].tap()
    connect()
    review.tap()
    app.buttons["Allow"].tap()
    XCTAssertTrue(review.waitForNonExistence(timeout: 5))
    XCTAssertEqual(app.staticTexts["Dictation Privacy"].value as? String, "Complete")
    let ready = permissionsComplete
    app.buttons[ready ? "Done" : "Finish Later"].tap()
    let session = app.switches["Dictation session"]
    XCTAssertTrue(session.waitForExistence(timeout: 5))
    XCTAssertEqual(session.isEnabled, ready)
    XCTAssertEqual(app.buttons["Finish Setup"].exists, !ready)
    XCTAssertFalse(review.exists)
  }
}
