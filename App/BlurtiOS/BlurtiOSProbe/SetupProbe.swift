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

  func testFinishSetupAppearsOnlyWhileIncomplete() {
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
    XCTAssertTrue(app.navigationBars["Dictation"].waitForExistence(timeout: 5))
    XCTAssertFalse(app.switches["Dictation session"].exists)
    XCTAssertEqual(app.buttons["Finish Setup"].exists, !ready)
    XCTAssertFalse(review.exists)
  }

  func testPrivacyReviewInSettingsAfterFinishLater() {
    app.launchArguments = ["-BlurtNoKey"]
    app.launch()
    connect()
    let ready = permissionsComplete
    let review = app.buttons["Review Dictation Privacy"]
    review.tap()
    app.buttons["Not Now"].tap()
    XCTAssertTrue(review.waitForExistence(timeout: 5))
    app.buttons["Finish Later"].tap()
    let finish = app.buttons["Finish Setup"]
    XCTAssertTrue(finish.waitForExistence(timeout: 5))
    finish.tap()
    review.tap()
    app.buttons["Allow"].tap()
    XCTAssertTrue(review.waitForNonExistence(timeout: 5))
    app.buttons["Done"].tap()
    XCTAssertTrue(app.navigationBars["Dictation"].waitForExistence(timeout: 5))
    XCTAssertEqual(finish.exists, !ready)
  }
}
