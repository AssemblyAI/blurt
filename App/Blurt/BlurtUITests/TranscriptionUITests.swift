import XCTest

/// The main window's transcription features: the Recent history (its filter,
/// search, ⌘F, opening, deleting), the transcript sheet (speaker turns, Plain
/// text, a task on the LLM), the toolbar's Record and Browse, and the
/// auto-record setting. (Recording itself is in `LiveRecordingUITests`.)
///
/// Runs on the ready screen against a seeded, throwaway history
/// (`-BlurtUITestSeedHistory`: a two-speaker recording, a dictation, a
/// read-aloud clip) and a canned transport standing in for the async API and
/// the LLM Gateway, so nothing touches the network or the user's history.
final class TranscriptionUITests: BlurtUITestCase {
  override var extraLaunchArguments: [String] {
    [UITestIdentifiers.readyLaunchArgument, UITestIdentifiers.seedHistoryLaunchArgument]
  }

  // MARK: - Recent list

  func testSeededHistoryIsListedAndFiltered() {
    mainWindow()
    XCTAssertTrue(row(titled: UITestIdentifiers.seededRecordingTitle).waitForExistence(timeout: 10))
    XCTAssertTrue(row(titled: UITestIdentifiers.seededDictationText).exists)
    XCTAssertTrue(row(titled: UITestIdentifiers.seededReadText).exists)

    selectFilter("Dictations")
    XCTAssertTrue(row(titled: UITestIdentifiers.seededDictationText).waitForExistence(timeout: 5))
    XCTAssertFalse(row(titled: UITestIdentifiers.seededRecordingTitle).exists, "Dictations hides recordings")

    selectFilter("Recordings")
    XCTAssertTrue(row(titled: UITestIdentifiers.seededRecordingTitle).waitForExistence(timeout: 5))
    XCTAssertFalse(row(titled: UITestIdentifiers.seededDictationText).exists, "Recordings hides dictations")

    selectFilter("Files")
    XCTAssertFalse(row(titled: UITestIdentifiers.seededRecordingTitle).exists, "Files hides recordings")

    selectFilter("Read Aloud")
    XCTAssertTrue(row(titled: UITestIdentifiers.seededReadText).waitForExistence(timeout: 5))
    XCTAssertFalse(row(titled: UITestIdentifiers.seededRecordingTitle).exists, "Spoken hides recordings")

    selectFilter("All")
    XCTAssertTrue(row(titled: UITestIdentifiers.seededRecordingTitle).waitForExistence(timeout: 5))
  }

  func testSearchFiltersAndFindFocusesIt() {
    mainWindow()
    XCTAssertTrue(row(titled: UITestIdentifiers.seededRecordingTitle).waitForExistence(timeout: 10))

    // ⌘F puts the cursor in the search field; typing filters at once. "roadmap"
    // is only in the recording's transcript, not its title: a full-text match.
    app.typeKey("f", modifierFlags: .command)
    app.typeText("roadmap")
    XCTAssertTrue(row(titled: UITestIdentifiers.seededRecordingTitle).waitForExistence(timeout: 5))
    XCTAssertFalse(row(titled: UITestIdentifiers.seededDictationText).exists)

    // Nothing matches: the system's no-results state.
    // The window's toolbar search, the only search field in the main window.
    let search = app.windows[UITestIdentifiers.mainWindowTitle].searchFields.firstMatch
    XCTAssertTrue(search.exists, "The main window should have a search field")
    search.typeText("zzqx")
    XCTAssertTrue(
      text(containing: "No results").waitForExistence(timeout: 5), "A search with no matches should say so"
    )
  }

  func testSearchCanWidenTheFilterWithoutLosingTheQuery() {
    let main = mainWindow()
    selectFilter("Dictations")
    app.typeKey("f", modifierFlags: .command)
    let search = main.searchFields.firstMatch
    XCTAssertTrue(search.waitForExistence(timeout: 5))
    search.typeText("roadmap")
    XCTAssertTrue(text(containing: "No results").waitForExistence(timeout: 5))

    // macOS prefixes the scope's title with “Search” on some releases.
    let all = main.buttons.matching(NSPredicate(format: "title ENDSWITH 'All' OR label ENDSWITH 'All'")).firstMatch
    XCTAssertTrue(all.waitForExistence(timeout: 5))
    all.click()
    XCTAssertTrue(row(titled: UITestIdentifiers.seededRecordingTitle).waitForExistence(timeout: 5))
    XCTAssertEqual(search.value as? String, "roadmap")
    XCTAssertFalse(row(titled: UITestIdentifiers.seededDictationText).exists)
  }

  func testDismissingSearchRestoresKeyboardNavigation() {
    let main = mainWindow()
    let recording = row(titled: UITestIdentifiers.seededRecordingTitle)
    XCTAssertTrue(recording.waitForExistence(timeout: 10))
    recording.click()
    app.typeKey("f", modifierFlags: .command)
    main.searchFields.firstMatch.typeText("roadmap")
    let dictation = row(titled: UITestIdentifiers.seededDictationText)
    XCTAssertTrue(dictation.waitForNonExistence(timeout: 5))
    app.typeKey(.escape, modifierFlags: [])
    XCTAssertTrue(dictation.waitForExistence(timeout: 5))
    openNextDictation()
  }

  func testReturningToLibraryRestoresKeyboardNavigation() {
    let main = mainWindow()
    let recording = row(titled: UITestIdentifiers.seededRecordingTitle)
    XCTAssertTrue(recording.waitForExistence(timeout: 10))
    recording.doubleClick()
    XCTAssertTrue(viewPicker.waitForExistence(timeout: 5))
    let edit = app.menuBars.menuBarItems["Edit"]
    edit.click()
    let find = edit.menuItems["Find"]
    XCTAssertTrue(find.exists)
    XCTAssertFalse(find.isEnabled)
    app.typeKey(.escape, modifierFlags: [])
    app.typeKey(.escape, modifierFlags: [])
    XCTAssertTrue(main.menuButtons[UITestIdentifiers.libraryFilterMenu].waitForExistence(timeout: 5))
    openNextDictation()
  }

  private func openNextDictation() {
    app.typeKey(.downArrow, modifierFlags: [])
    app.typeKey(.return, modifierFlags: [])
    XCTAssertTrue(viewPicker.waitForExistence(timeout: 5))
    XCTAssertTrue(windowText(containing: UITestIdentifiers.seededDictationText).exists)
  }

  // MARK: - Rename

  func testRenameFromFileMenuCommitsWhenSelectingAnotherRow() throws {
    let main = mainWindow()
    let recording = row(titled: UITestIdentifiers.seededRecordingTitle)
    XCTAssertTrue(recording.waitForExistence(timeout: 10))
    recording.click()
    let file = app.menuBars.menuBarItems["File"]
    file.click()
    file.menuItems["Rename"].click()
    let field = main.textFields[UITestIdentifiers.recordingNameField]
    XCTAssertTrue(field.waitForExistence(timeout: 5))
    var findings: [String] = []
    try audit("Recording name field", into: &findings)
    let name = "Design Review"
    field.typeText(name)
    let dictation = row(titled: UITestIdentifiers.seededDictationText)
    dictation.click()
    XCTAssertTrue(field.waitForNonExistence(timeout: 5))
    XCTAssertTrue(row(titled: name).exists)
    file.click()
    XCTAssertFalse(file.menuItems["Rename"].isEnabled, "Dictations have no recording name")
    app.typeKey(.escape, modifierFlags: [])
    assertNoAccessibilityIssues(findings)
  }

  func testRenameRecordingInLibraryAndTranscript() {
    let main = mainWindow()
    let recording = row(titled: UITestIdentifiers.seededRecordingTitle)
    XCTAssertTrue(recording.waitForExistence(timeout: 10))
    recording.click()
    recording.rightClick()
    main.menuItems["Rename"].click()
    let field = main.textFields[UITestIdentifiers.recordingNameField]
    XCTAssertTrue(field.waitForExistence(timeout: 5))
    XCTAssertEqual(field.value as? String, UITestIdentifiers.seededRecordingTitle)
    capture(main, "Library editor")
    let name = "Friday Launch Review"
    field.typeText(name)
    app.typeKey(.return, modifierFlags: [])
    XCTAssertTrue(field.waitForNonExistence(timeout: 5))
    let renamed = row(titled: name)
    XCTAssertTrue(renamed.waitForExistence(timeout: 5))
    capture(main, "Renamed recording")
    renamed.doubleClick()
    let rename = main.buttons[UITestIdentifiers.renameRecordingButton]
    XCTAssertTrue(rename.waitForExistence(timeout: 5))
    XCTAssertTrue(text(containing: name).exists)
    capture(main, "Transcript")
    rename.click()
    XCTAssertTrue(field.waitForExistence(timeout: 5))
    field.typeText("Discard this")
    app.typeKey(.escape, modifierFlags: [])
    XCTAssertTrue(field.waitForNonExistence(timeout: 5))
    XCTAssertTrue(text(containing: name).exists, "Escape cancels the edit without leaving the page")
    rename.click()
    XCTAssertTrue(field.waitForExistence(timeout: 5))
    let revised = "Launch Decisions"
    field.typeText(revised)
    capture(main, "Transcript editor")
    app.typeKey(.return, modifierFlags: [])
    XCTAssertTrue(text(containing: revised).waitForExistence(timeout: 5))
    app.typeKey(.escape, modifierFlags: [])
    XCTAssertTrue(row(titled: revised).waitForExistence(timeout: 5))
    XCTAssertFalse(viewPicker.exists)
  }

  // MARK: - Open item

  func testOpeningARecordingShowsSpeakersPlainTextAndATask() {
    mainWindow()
    let recording = row(titled: UITestIdentifiers.seededRecordingTitle)
    XCTAssertTrue(recording.waitForExistence(timeout: 10))
    recording.doubleClick()

    // Full: the turns, each under its speaker.
    XCTAssertTrue(windowText(containing: "Speaker A").waitForExistence(timeout: 5), "Full shows speaker A's turn")
    XCTAssertTrue(windowText(containing: "Speaker B").exists, "Full shows speaker B's turn")
    XCTAssertTrue(windowText(containing: UITestIdentifiers.seededRecordingSpeakerA).exists)

    // Plain Text: the same words, no labels.
    showView("Plain Text")
    let plain = "\(UITestIdentifiers.seededRecordingSpeakerA) \(UITestIdentifiers.seededRecordingSpeakerB)"
    XCTAssertTrue(windowText(containing: plain).waitForExistence(timeout: 5), "Plain Text shows the unlabelled words")

    // A task: the canned gateway's answer lands in the text area.
    showView("Meeting Notes")
    XCTAssertTrue(
      windowText(containing: UITestIdentifiers.cannedTaskResult).waitForExistence(timeout: 10),
      "Meeting Notes shows the LLM's result"
    )

    // Esc pops back to the Library, as the navigation's back button does.
    app.typeKey(.escape, modifierFlags: [])
    XCTAssertFalse(viewPicker.waitForExistence(timeout: 2), "Esc returns to the Library")
  }

  func testDeleteAsksThenRemovesTheEntry() {
    mainWindow()
    let dictation = row(titled: UITestIdentifiers.seededDictationText)
    XCTAssertTrue(dictation.waitForExistence(timeout: 10))
    dictation.rightClick()
    let delete = app.menuItems["Delete…"]
    XCTAssertTrue(delete.waitForExistence(timeout: 5), "The row's menu offers Delete…")
    delete.click()

    // The confirmation — a sheet on the window — with Delete as the
    // destructive choice. Scoped to the sheet: a bare query also matches the
    // Touch Bar's Delete.
    let confirm = app.windows[UITestIdentifiers.mainWindowTitle].sheets.buttons["Delete"].firstMatch
    XCTAssertTrue(confirm.waitForExistence(timeout: 5), "Deleting asks first")
    confirm.click()
    let gone = NSPredicate(format: "exists == false")
    expectation(for: gone, evaluatedWith: row(titled: UITestIdentifiers.seededDictationText))
    waitForExpectations(timeout: 5)
    XCTAssertTrue(row(titled: UITestIdentifiers.seededRecordingTitle).exists, "Only that entry goes")
  }

  // MARK: - Controls and settings

  func testToolbarControlsAndAutoRecordSetting() {
    let main = mainWindow()
    XCTAssertTrue(main.buttons[UITestIdentifiers.transcribeRecordButton].waitForExistence(timeout: 10))
    XCTAssertTrue(main.buttons[UITestIdentifiers.transcribeRecordButton].isEnabled)
    XCTAssertTrue(main.buttons[UITestIdentifiers.transcribeBrowseButton].exists)

    let settings = openSettingsWindow()
    let toggle = settings.descendants(matching: .any)[UITestIdentifiers.autoRecordToggle].firstMatch
    XCTAssertTrue(toggle.waitForExistence(timeout: 5), "Settings › General has Auto-record meetings")
    // AppKit can expose a switch's accessible name as its title or label.
    let name = UITestIdentifiers.autoRecordTitle
    XCTAssertTrue(
      toggle.title.contains(name) || toggle.label.contains(name),
      "The switch must announce its name: \(toggle.debugDescription)"
    )
    XCTAssertEqual(toggle.value as? Int, 0, "Auto-record is off until the user turns it on")
    toggle.click()
    XCTAssertEqual(toggle.value as? Int, 1)
    toggle.click()
    XCTAssertEqual(toggle.value as? Int, 0)
  }

  // MARK: - Helpers

  private func capture(_ window: XCUIElement, _ name: String) {
    let attachment = XCTAttachment(screenshot: window.screenshot())
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }

  /// A kind from the toolbar's Filter menu.
  private func selectFilter(_ title: String) {
    let menu = app.windows[UITestIdentifiers.mainWindowTitle].menuButtons[UITestIdentifiers.libraryFilterMenu]
    XCTAssertTrue(menu.waitForExistence(timeout: 3), "The Filter menu not found")
    menu.click()
    app.menuItems[title].click()
  }
}
