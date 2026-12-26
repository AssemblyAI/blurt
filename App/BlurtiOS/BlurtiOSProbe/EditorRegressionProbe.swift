import XCTest

/// Use the in-memory Library and the installed Blurt keyboard.
@MainActor
final class EditorRegressionProbe: XCTestCase {
  private let app = XCUIApplication()

  private func launch() {
    continueAfterFailure = false
    app.launchArguments = ["-BlurtUITestKey", "-SetupFinished", "YES"]
    app.launch()
  }

  func testSettingsLinkProtectsShortcut() {
    openWordsEditor("Add Shortcut")
    checkDraft(field: app.textFields["Spoken phrase"], destination: "Settings")
  }

  func testSettingsLinkProtectsTerms() {
    openWordsEditor("Add Key Terms")
    checkDraft(field: app.textFields.firstMatch, destination: "Settings")
  }

  private func openWordsEditor(_ title: String) {
    launch()
    app.tabBars.buttons["Words"].tap()
    let add = app.buttons[title]
    // Saved terms can push the Add buttons offscreen on an iPhone SE.
    if !add.exists { app.swipeUp() }
    add.tap()
  }

  func testWordsLinkProtectsStyle() {
    launch()
    app.buttons["Settings"].tap()
    app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Writing Style'")).firstMatch.tap()
    app.buttons["New Style"].tap()
    checkDraft(field: app.textFields["Style name"], destination: "Words")
  }

  private func checkDraft(field: XCUIElement, destination: String) {
    field.tap()
    KeyboardMeasure.bringUpBlurt(app)
    field.typeText("Test")
    KeyboardMeasure.waitUntilSettled(app)
    app.buttons["Keyboard menu"].firstMatch.tap()
    let link = KeyboardMeasure.menuLink(app, named: destination)
    link.tap()
    let warning = app.alerts["Discard changes?"]
    XCTAssertTrue(warning.waitForExistence(timeout: 5))
    warning.buttons["Keep Editing"].tap()
    XCTAssertEqual(field.value as? String, "Test")
    app.buttons["Keyboard menu"].firstMatch.tap()
    link.tap()
    warning.buttons["Discard Changes"].tap()
    XCTAssertTrue(app.navigationBars[destination].waitForExistence(timeout: 5))
  }

  func testLibraryLeavesEditModeWhenEmptied() {
    launch()
    app.tabBars.buttons["Library"].tap()
    let note = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Fresh note'")).firstMatch
    func createNote() {
      app.buttons["New Voice Note"].tap()
      app.textViews["Voice note"].typeText("Fresh note")
      app.buttons["Save"].tap()
      XCTAssertTrue(note.waitForExistence(timeout: 5))
    }
    createNote()
    app.buttons["Edit"].tap()
    app.images["minus.circle.fill"].firstMatch.tap()
    app.buttons["Delete"].tap()
    app.alerts.buttons["Delete"].tap()
    XCTAssertTrue(app.staticTexts["No Dictations"].waitForExistence(timeout: 5))
    createNote()
    note.tap()
    XCTAssertTrue(app.navigationBars["Dictation"].waitForExistence(timeout: 5))
  }
}
