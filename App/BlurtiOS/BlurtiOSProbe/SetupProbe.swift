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

  func testSessionAvailabilityAfterSetup() {
    app.launchArguments = ["-BlurtNoKey"]
    app.launch()
    connect()
    let ready = permissionsComplete
    let review = app.buttons["Review Dictation Privacy"]
    review.tap()
    app.buttons["Allow"].tap()
    XCTAssertTrue(review.waitForNonExistence(timeout: 5))
    XCTAssertEqual(app.staticTexts["Dictation Privacy"].value as? String, "Complete")
    app.buttons[ready ? "Done" : "Finish Later"].tap()
    let session = app.switches["Dictation session"]
    XCTAssertTrue(session.waitForExistence(timeout: 5))
    XCTAssertEqual(session.isEnabled, ready)
    if !ready { XCTAssertEqual(session.value as? String, "0") }
    XCTAssertEqual(app.buttons["Finish Setup"].exists, !ready)
    XCTAssertFalse(review.exists)
  }

  func testPrivacyReviewInSettingsAfterFinishLater() {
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
    app.buttons["Done"].tap()
    XCTAssertTrue(app.switches["Dictation session"].waitForExistence(timeout: 5))
    XCTAssertFalse(privacyHint.exists)
  }
}
