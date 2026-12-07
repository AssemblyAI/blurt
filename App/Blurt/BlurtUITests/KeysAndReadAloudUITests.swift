import XCTest

/// Every trigger key and what it can do, end to end through the real key tap
/// (the harness drives its gate and callbacks — see `UITestHarnessView`): each
/// key dictating, a key turned off, the read-aloud and ask keys, the dictation
/// key interrupting a read, a key's own dictation style, the Settings Keys tab
/// that binds them, and text shortcuts expanding in what's pasted. Read-aloud
/// runs offline: the selection is
/// `UITestIdentifiers.cannedSelection`, and the stub speaker reports what it
/// was asked to read on the harness's Spoken read-out.
final class KeysAndReadAloudUITests: BlurtUITestCase {
  /// Each `TriggerKey`'s label, as the harness's key picker lists it. Spelled
  /// out because this bundle doesn't link the engine.
  private let allKeys = ["right ⌘", "right ⌥", "fn", "left ⌘", "left ⌥", "left ⌃", "right ⌃"]

  // MARK: - Every key

  /// Each key, set to dictate, records on a press and pastes on its release.
  /// Each but the bound key, set to off, then starts nothing.
  func testEveryKeyDictatesAndCanBeTurnedOff() {
    let harness = readyHarness()
    for key in allKeys {
      pick(key, in: harness)
      harness.buttons[UITestIdentifiers.harnessSetDictate].click()
      let transcript = "Dictated with \(key)."
      setTranscript(transcript, in: harness)
      dictate(in: harness, expecting: transcript, "\(key) should dictate")
    }
    for key in allKeys.dropFirst() {
      pick(key, in: harness)
      harness.buttons[UITestIdentifiers.harnessSetOff].click()
      harness.buttons[UITestIdentifiers.hotkeyPressButton].click()
      // wall-clock-ok: an absence check — a key turned off must start nothing; a slow runner only makes it pass
      sleep(1)
      XCTAssertEqual(status(in: harness), UITestIdentifiers.statusIdle, "\(key), turned off, should start nothing")
      harness.buttons[UITestIdentifiers.hotkeyReleaseButton].click()
    }
  }

  // MARK: - Read aloud and ask

  /// Left ⌥ reads aloud by default: a tap over a selection reads it, and
  /// nothing is recorded or pasted. Its next tap stops the read.
  func testReadAloudKeyReadsTheSelection() {
    let harness = readyHarness()
    startRead(in: harness)
    XCTAssertEqual(status(in: harness), UITestIdentifiers.statusIdle, "A read should not record")
    XCTAssertEqual(pasted(in: harness), "", "A read should paste nothing")

    harness.buttons[UITestIdentifiers.hotkeyPressButton].click()
    harness.buttons[UITestIdentifiers.hotkeyTapReleaseButton].click()
    waitForLabel(reading(in: harness), equals: "no", "The read key's next tap should stop the read")
  }

  /// Pressing the dictation key during a read stops the read and dictates.
  func testDictationKeyInterruptsARead() {
    let harness = readyHarness()
    startRead(in: harness)
    pick("right ⌘", in: harness)
    harness.buttons[UITestIdentifiers.hotkeyPressButton].click()
    waitForLabel(reading(in: harness), equals: "no", "The dictation key should stop the read")
    waitForLabel(statusLabel(in: harness), equals: UITestIdentifiers.statusRecording, "…and start dictating")
    harness.buttons[UITestIdentifiers.hotkeyReleaseButton].click()
    waitForLabel(
      pastedLabel(in: harness),
      equals: UITestIdentifiers.defaultCannedTranscript,
      timeout: 15,
      "The dictation should paste"
    )
  }

  /// A key set to ask, held over a selection, records the request and reads
  /// the answer aloud; the request itself is never pasted.
  func testAskKeyAnswersAboutTheSelection() {
    let harness = readyHarness()
    bind("left ⌃", with: UITestIdentifiers.harnessSetAsk, in: harness)
    setTranscript("Summarize this.", in: harness)
    harness.buttons[UITestIdentifiers.hotkeyPressButton].click()
    waitForLabel(statusLabel(in: harness), equals: UITestIdentifiers.statusRecording, "A held ask should record")
    harness.buttons[UITestIdentifiers.hotkeyReleaseButton].click()
    waitForLabel(
      spoken(in: harness), equals: "Answer to: Summarize this.", timeout: 15, "The answer should be read aloud"
    )
    XCTAssertEqual(pasted(in: harness), "", "The request should not be pasted")
  }

  // MARK: - Styles

  /// A style made in Settings shows up as a Keys tab row. The bound key
  /// dictates with the main window's style; the key given "No custom style"
  /// sends none.
  func testEachKeyDictatesWithItsOwnStyle() {
    let harness = readyHarness()
    let settings = openSettingsWindow()
    addStyle(named: "Casual", instructions: "keep it breezy", in: settings)

    // The window's title follows its tab, so find it afresh before switching.
    let keys = selectSettingsTab(openSettingsWindow(), named: UITestIdentifiers.keysSettingsTab)
    XCTAssertTrue(
      keys.popUpButtons[UITestIdentifiers.actionKeyPicker("Dictate: Casual")].waitForExistence(timeout: 5),
      "The new style should have a row"
    )
    let plain = keys.popUpButtons[UITestIdentifiers.actionKeyPicker("Dictate: No custom style")]
    plain.click()
    plain.menuItems["Right Option"].click()

    harness.click()
    pick("right ⌘", in: harness)
    dictate(in: harness, expecting: UITestIdentifiers.defaultCannedTranscript, "The bound key should dictate")
    XCTAssertTrue(
      sentStyle(in: harness).contains("keep it breezy"),
      "The bound key should send the main window's style (got: \(sentStyle(in: harness)))"
    )

    pick("right ⌥", in: harness)
    setTranscript("Plain words.", in: harness)
    dictate(in: harness, expecting: "Plain words.", "Right ⌥ should dictate")
    XCTAssertEqual(sentStyle(in: harness), "—", "A key set to No custom style should send none")
  }

  // MARK: - The Settings Keys tab

  /// The Keys tab has a key pop-up per action, and one activation pop-up. On
  /// a reset launch right ⌘ dictates, and its pop-up offers None like every
  /// other row; left ⌥ reads aloud; nothing asks.
  func testKeysTabListsEveryAction() {
    let keys = openKeys()

    let actions = [
      "Dictate", "Dictate: No custom style", KeyActionName.readAloud, KeyActionName.ask,
      KeyActionName.rewrite, KeyActionName.compose, KeyActionName.command,
    ]
    for action in actions {
      XCTAssertTrue(
        keys.popUpButtons[UITestIdentifiers.actionKeyPicker(action)].exists,
        "The tab should list a key pop-up for \(action)"
      )
    }
    XCTAssertTrue(keys.popUpButtons[UITestIdentifiers.activationPicker].exists)
    XCTAssertEqual(
      keys.popUpButtons[UITestIdentifiers.actionKeyPicker(KeyActionName.readAloud)].value as? String, "Left Option"
    )
    XCTAssertEqual(keys.popUpButtons[UITestIdentifiers.actionKeyPicker(KeyActionName.ask)].value as? String, "None")

    let dictate = keys.popUpButtons[UITestIdentifiers.actionKeyPicker("Dictate")]
    XCTAssertEqual(dictate.value as? String, "Right Command")
    dictate.click()
    XCTAssertTrue(dictate.menuItems["Right Command"].waitForExistence(timeout: 5))
    XCTAssertTrue(dictate.menuItems["None"].exists, "Dictate can be set to None, like any action")
    // Close the menu by re-choosing the current item, leaving the setting as it was.
    dictate.menuItems["Right Command"].click()
  }

  /// Dictation moves to another key, and the key it left can take another
  /// action: dictate with right ⌥, read aloud with right ⌘, and both stick.
  func testDictationMovesToAnotherKey() {
    let keys = openKeys()
    let dictate = keys.popUpButtons[UITestIdentifiers.actionKeyPicker("Dictate")]
    let read = keys.popUpButtons[UITestIdentifiers.actionKeyPicker(KeyActionName.readAloud)]

    dictate.click()
    app.menuItems["Right Option"].click()
    read.click()
    app.menuItems["Right Command"].click()

    XCTAssertEqual(read.value as? String, "Right Command")
    XCTAssertEqual(dictate.value as? String, "Right Option")
  }

  /// The activation mode persists: the tab shows it again after another pane.
  func testActivationPersists() {
    openKeys().popUpButtons[UITestIdentifiers.activationPicker].click()
    app.menuItems["Hold"].click()

    let settings = openSettingsWindow()
    let reopened = selectSettingsTab(settings, named: UITestIdentifiers.keysSettingsTab)
    XCTAssertEqual(
      reopened.popUpButtons[UITestIdentifiers.activationPicker].value as? String,
      "Hold",
      "The mode should survive leaving the tab"
    )
  }

  /// Opens Settings on the Keys tab and returns it.
  private func openKeys() -> XCUIElement {
    selectSettingsTab(openSettingsWindow(), named: UITestIdentifiers.keysSettingsTab)
  }

  // MARK: - Text shortcuts

  /// A text shortcut added in Settings expands in what a dictation pastes.
  func testTextShortcutExpandsInADictation() {
    let harness = readyHarness()
    let settings = openSettingsWindow()
    let vocabulary = selectSettingsTab(settings, named: UITestIdentifiers.vocabularySettingsTab)
    vocabulary.anyDescendant(identified: UITestIdentifiers.textShortcutAdd).click()
    let sheet = vocabulary.sheets.firstMatch
    XCTAssertTrue(sheet.waitForExistence(timeout: 5), "The shortcut sheet should open")
    fill("my email", into: UITestIdentifiers.textShortcutTrigger, in: sheet)
    fill("alex@example.com", into: UITestIdentifiers.textShortcutExpansion, in: sheet)
    sheet.buttons[UITestIdentifiers.textShortcutSave].click()
    XCTAssertTrue(sheet.waitForNonExistence(timeout: 5), "Save should dismiss the sheet")

    harness.click()
    setTranscript("Send it to my email.", in: harness)
    harness.buttons[UITestIdentifiers.hotkeyPressButton].click()
    waitForLabel(statusLabel(in: harness), equals: UITestIdentifiers.statusRecording)
    harness.buttons[UITestIdentifiers.hotkeyReleaseButton].click()
    waitForText(
      pastedLabel(in: harness),
      containing: "alex@example.com",
      "The pasted text should carry the expansion (got: \(pasted(in: harness)))",
      timeout: 15
    )
  }
}
