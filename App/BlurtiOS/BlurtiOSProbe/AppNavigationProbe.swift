import XCTest

/// Simulator checks for the app shell. Both launches use an in-memory key
/// store, and neither turns on a session or submits a credential.
@MainActor
final class AppNavigationProbe: XCTestCase {
  func testSetup() throws {
    let app = XCUIApplication()
    app.launchArguments = ["-BlurtNoKey"]
    app.launch()
    XCTAssertTrue(app.buttons["Use an API Key"].waitForExistence(timeout: 5))
    try audit(app)
    app.buttons["Use an API Key"].tap()
    XCTAssertTrue(app.secureTextFields.firstMatch.waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["Connect"].isEnabled)
    app.buttons["Cancel"].tap()
    XCTAssertTrue(app.buttons["Use an API Key"].waitForExistence(timeout: 5))
  }

  func testNavigation() throws {
    let app = XCUIApplication()
    app.launchArguments = ["-BlurtUITestKey", "-SetupFinished", "YES"]
    app.launch()
    XCTAssertTrue(app.switches["Dictation session"].waitForExistence(timeout: 5))
    XCTAssertFalse(app.textViews["Try it here"].exists)
    try audit(app)
    app.tabBars.buttons["Library"].tap()
    XCTAssertTrue(app.staticTexts["No Dictations"].waitForExistence(timeout: 5))
    try audit(app)
    app.tabBars.buttons["Words"].tap()
    XCTAssertTrue(app.buttons["Add Shortcut"].waitForExistence(timeout: 5))
    try audit(app)
    app.buttons["Add Shortcut"].tap()
    XCTAssertTrue(app.navigationBars["New Shortcut"].waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["Save"].isEnabled)
    app.buttons["Cancel"].tap()
    app.buttons["Settings"].tap()
    XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
    try audit(app)
    app.buttons["Done"].tap()
    app.tabBars.buttons["Dictation"].tap()
    XCTAssertTrue(app.switches["Dictation session"].waitForExistence(timeout: 5))
  }

  func testVoiceNote() {
    let app = XCUIApplication()
    app.launchArguments = ["-BlurtUITestKey", "-SetupFinished", "YES"]
    app.launch()
    app.tabBars.buttons["Library"].tap()
    let compose = app.buttons["New Voice Note"]
    let toolbarCompose = app.navigationBars.buttons["New Voice Note"]
    XCTAssertTrue(compose.waitForExistence(timeout: 5))
    XCTAssertFalse(toolbarCompose.exists)
    compose.tap()
    let field = app.textViews.firstMatch
    XCTAssertTrue(field.waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["Save"].isEnabled)
    field.typeText("A draft")
    app.buttons["Cancel"].tap()
    app.buttons["Discard Changes"].tap()
    XCTAssertTrue(app.staticTexts["No Dictations"].waitForExistence(timeout: 5))
    compose.tap()
    field.typeText("Meet Friday")
    app.buttons["Save"].tap()
    let notes = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Meet Friday'"))
    XCTAssertTrue(notes.firstMatch.waitForExistence(timeout: 5))
    XCTAssertEqual(notes.count, 1)
    XCTAssertTrue(toolbarCompose.isHittable)
    let search = app.searchFields.firstMatch
    XCTAssertTrue(search.waitForExistence(timeout: 5))
    XCTAssertTrue(search.isHittable)
    search.tap()
    search.typeText("Monday")
    XCTAssertTrue(notes.firstMatch.waitForNonExistence(timeout: 3))
  }

  func testRecentPreviewsFitAboveTabBar() throws {
    let app = XCUIApplication()
    app.launchArguments = ["-BlurtUITestKey", "-SetupFinished", "YES"]
    app.launch()
    app.tabBars.buttons["Library"].tap()
    for number in 1...6 {
      app.buttons["New Voice Note"].tap()
      app.textViews.firstMatch.typeText("Draft \(number)")
      app.buttons["Save"].tap()
    }
    app.tabBars.buttons["Dictation"].tap()
    let rows = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Draft '"))
    XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
    let visible = rows.allElementsBoundByIndex
    XCTAssertLessThanOrEqual(visible.count, 5)
    XCTAssertTrue(rows.firstMatch.label.hasPrefix("Draft 6"))
    let last = try XCTUnwrap(visible.last)
    XCTAssertLessThan(last.frame.maxY, app.tabBars.firstMatch.frame.minY)
    app.swipeUp()
    XCTAssertEqual(rows.count, visible.count)
    XCTAssertTrue(app.navigationBars["Dictation"].exists)
  }

  func testLongShortcutDraft() {
    let app = XCUIApplication()
    app.launchArguments = ["-BlurtUITestKey", "-SetupFinished", "YES"]
    app.launch()
    app.tabBars.buttons["Words"].tap()
    app.buttons["Add Shortcut"].tap()
    let phrase = app.textFields["Spoken phrase"]
    XCTAssertTrue(phrase.waitForExistence(timeout: 5))
    let draft = String(repeating: "long phrase ", count: 5) + "ending"
    phrase.tap()
    phrase.typeText(draft)
    XCTAssertEqual(phrase.value as? String, draft)
    let replacement = app.textFields["Replacement text"]
    replacement.tap()
    let lines = String(repeating: "Line\n", count: 24) + "Last line"
    app.typeText(lines)
    XCTAssertEqual(replacement.value as? String, lines)
    // A custom keyboard exposes keys without an enclosing Keyboard element.
    XCTAssertLessThanOrEqual(replacement.frame.maxY, app.keys.firstMatch.frame.minY)
    XCTAssertFalse(app.buttons["Save"].isEnabled)
    app.buttons["Cancel"].tap()
    let discard = app.buttons["Discard Changes"]
    XCTAssertTrue(discard.waitForExistence(timeout: 3))
    discard.tap()
    XCTAssertTrue(app.buttons["Add Shortcut"].waitForExistence(timeout: 5))
  }

  func testPresetRow() throws {
    let app = XCUIApplication()
    app.launchArguments = ["-BlurtUITestKey", "-BlurtSettings"]
    app.launch()
    let styles = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Writing Style'")).firstMatch
    _ = try height(styles, in: app)
    styles.tap()
    XCTAssertTrue(app.navigationBars["Writing Styles"].buttons.firstMatch.waitForExistence(timeout: 5))
    app.navigationBars["Writing Styles"].buttons.firstMatch.tap()
    XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
    styles.tap()
    app.buttons["New Style"].tap()
    let row = app.buttons["Use a Preset"]
    XCTAssertTrue(row.waitForExistence(timeout: 5))
    row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    let choice = app.buttons["Professional"]
    XCTAssertTrue(choice.waitForExistence(timeout: 3))
    choice.tap()
    XCTAssertEqual(app.textFields["Style name"].value as? String, "Professional")
    XCTAssertTrue(app.buttons["Save"].isEnabled)
    row.tap()
    app.buttons["Casual"].tap()
    let confirmation = app.alerts["Replace this draft?"]
    XCTAssertTrue(confirmation.waitForExistence(timeout: 3))
    confirmation.buttons["Cancel"].tap()
    XCTAssertEqual(app.textFields["Style name"].value as? String, "Professional")
    row.tap()
    app.buttons["Casual"].tap()
    confirmation.buttons["Replace"].tap()
    XCTAssertEqual(app.textFields["Style name"].value as? String, "Casual")
  }

  func testImportSelection() {
    let app = XCUIApplication()
    app.launchArguments = ["-BlurtUITestKey", "-BlurtImportTerms"]
    app.launch()
    XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 5))
    for name in ["Blurt", "AssemblyAI", "Figma", "Kubernetes"] {
      let term = app.buttons[name]
      if term.exists, term.isSelected { term.tap() }
    }
    XCTAssertFalse(app.buttons["Add"].isEnabled)
    let select = app.buttons["Select All"]
    if select.exists {
      select.tap()
      let deselect = app.buttons["Deselect All"]
      XCTAssertTrue(deselect.waitForExistence(timeout: 3))
      deselect.tap()
      XCTAssertFalse(app.buttons["Add"].isEnabled)
    }
    app.buttons["Cancel"].tap()
  }

  func testSoundPicker() throws {
    let app = XCUIApplication()
    app.launchArguments = ["-BlurtUITestKey", "-BlurtSettings"]
    app.launch()
    let sounds = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Dictation Sound'")).firstMatch
    _ = try height(sounds, in: app)
    sounds.tap()
    XCTAssertTrue(app.buttons["None"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.buttons["Orchestra"].exists)
    try app.performAccessibilityAudit(for: [.textClipped, .contrast, .hitRegion])
    let search = app.searchFields.firstMatch
    search.tap()
    search.typeText(" None ")
    XCTAssertTrue(app.buttons["None"].waitForExistence(timeout: 3))
    XCTAssertFalse(app.buttons["Orchestra"].exists)
  }

  /// The live-resize audit loses rows as soon as a List moves them offscreen.
  /// Measure those rows after scrolling to them in a separate launch at AX XXXL.
  /// Keep clipping, contrast and all other checks on the live screens.
  private func audit(_ app: XCUIApplication) throws {
    try app.performAccessibilityAudit(for: .all.subtracting(.dynamicType))
  }

  func testLargestText() throws {
    let regular = try measureRows(size: "UICTContentSizeCategoryL")
    let largest = try measureRows(size: "UICTContentSizeCategoryAccessibilityXXXL")
    for (normal, enlarged) in zip(regular, largest) {
      XCTAssertGreaterThan(enlarged, normal)
    }
  }

  func testLastItemsAtLargestSize() {
    let app = XCUIApplication()
    let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
    app.launchArguments = ["-BlurtNoKey"] + largest
    app.launch()
    app.swipeUp()
    XCTAssertTrue(app.buttons["Use an API Key"].isHittable)
    let disclosure = app.staticTexts.matching(
      NSPredicate(format: "label BEGINSWITH 'AssemblyAI transcribes'")
    ).firstMatch
    XCTAssertTrue(disclosure.isHittable)
    XCTAssertLessThanOrEqual(disclosure.frame.maxY, app.frame.maxY)
    capture("welcome-bottom")
    app.launchArguments = ["-BlurtUITestKey", "-SetupFinished", "YES"] + largest
    app.launch()
    app.swipeUp()
    let hint = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Your dictations appear here'"))
      .firstMatch
    XCTAssertTrue(hint.isHittable)
    XCTAssertLessThan(hint.frame.maxY, app.tabBars.buttons["Words"].frame.minY)
    capture("home-bottom")
  }
}

extension AppNavigationProbe {
  func testDeletedNoteClosesInBothTabs() {
    let app = XCUIApplication()
    app.launchArguments = ["-BlurtUITestKey", "-SetupFinished", "YES"]
    app.launch()
    let home = app.tabBars.buttons["Dictation"]
    let library = app.tabBars.buttons["Library"]
    let note = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Lunch plans'")).firstMatch
    for deleteFromLibrary in [false, true] {
      library.tap()
      app.buttons["New Voice Note"].tap()
      app.textViews["Voice note"].typeText("Lunch plans")
      app.buttons["Save"].tap()
      if deleteFromLibrary {
        home.tap()
      } else {
        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("Lunch\n")
      }
      note.tap()
      let delete = app.buttons["Delete"]
      XCTAssertTrue(delete.waitForExistence(timeout: 5))
      (deleteFromLibrary ? library : home).tap()
      note.tap()
      delete.tap()
      app.sheets.buttons["Delete"].tap()
      let empty = app.staticTexts["No Dictations"]
      let recent = app.staticTexts["No Recent Dictations"]
      XCTAssertTrue((deleteFromLibrary ? empty : recent).waitForExistence(timeout: 5))
      (deleteFromLibrary ? home : library).tap()
      XCTAssertTrue((deleteFromLibrary ? recent : empty).waitForExistence(timeout: 5))
    }
  }

  private func capture(_ name: String) {
    let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    image.name = name
    image.lifetime = .keepAlways
    add(image)
  }

  private func measureRows(size: String) throws -> [CGFloat] {
    let app = XCUIApplication()
    let argument = ["-UIPreferredContentSizeCategoryName", size]
    app.launchArguments = ["-BlurtNoKey"] + argument
    app.launch()
    let key = try height(app.buttons["Use an API Key"], in: app)
    let explanation = try height(
      app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'AssemblyAI transcribes'")).firstMatch, in: app
    )
    // A launch-domain shortcut exercises a populated row without saving
    // anything in the simulator's defaults.
    let shortcuts = """
      [{"id":"653BBCB1-2543-4465-972A-E3DF93C06594","trigger":"work email","expansion":"hello@example.com"}]
      """
    // UserDefaults parses launch arguments as property lists. Quote the
    // JSON to keep it a string, the format TextShortcutStore reads.
    let value = try XCTUnwrap(String(data: JSONEncoder().encode(shortcuts), encoding: .utf8))
    app.launchArguments = ["-BlurtUITestKey", "-SetupFinished", "YES", "-BlurtTextShortcuts", value] + argument
    app.launch()
    let session = try height(app.switches["Dictation session"], in: app)
    let empty = try height(app.staticTexts["No Recent Dictations"], in: app)
    let hint = try height(
      app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Your dictations appear here'")).firstMatch,
      in: app
    )
    app.buttons["Settings"].tap()
    let handsFree = try height(
      app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Start dictating'")).firstMatch, in: app
    )
    // The setup button disappears once the keyboard is enabled.
    let settings = try height(
      app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Dictation Sound'")).firstMatch, in: app
    )
    app.buttons["Done"].tap()
    app.tabBars.buttons["Words"].tap()
    let add = try height(app.buttons["Add Shortcut"], in: app)
    let shortcut = try height(
      app.buttons.matching(NSPredicate(format: "label CONTAINS 'work email'")).firstMatch, in: app
    )
    return [key, explanation, session, empty, hint, settings, handsFree, add, shortcut]
  }

  private func height(_ element: XCUIElement, in app: XCUIApplication) throws -> CGFloat {
    for _ in 0..<5 {
      if element.exists, element.isHittable {
        return element.frame.height
      }
      app.swipeUp(velocity: .slow)
    }
    return try XCTUnwrap(element.exists && element.isHittable ? element.frame.height : nil)
  }
}
