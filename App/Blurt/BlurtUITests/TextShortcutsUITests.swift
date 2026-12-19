import XCTest

/// Drives the Settings window's text-shortcut table (on the Vocabulary pane)
/// and its editor sheet: add, edit, delete, remove with −, and the
/// duplicate-phrase refusal — plus the key-terms field above it. Offline — the
/// pane only reads and writes `UserDefaults`, which the UI-test launch resets,
/// so every case starts from an empty list.
final class TextShortcutsUITests: BlurtUITestCase {
  /// The whole lifecycle of one shortcut, asserted through the list the sheet
  /// writes back to — so the store write, the `@AppStorage` refresh and the
  /// table's double-click route into a row are all on the path.
  func testAddEditAndDeleteShortcut() {
    let pane = openTextShortcutsPane()

    addShortcut(in: pane, trigger: "work email", expansion: "me@example.com")
    XCTAssertTrue(
      rowText(in: pane, reading: "me@example.com").waitForExistence(timeout: 5),
      "A saved shortcut should appear in the list"
    )

    let sheet = openSheet(in: pane, byDoubleClicking: "me@example.com")
    let expansion = sheet.anyDescendant(identified: UITestIdentifiers.textShortcutExpansion)
    expansion.click()
    expansion.typeKey("a", modifierFlags: .command)
    expansion.typeText("you@example.com")
    sheet.buttons[UITestIdentifiers.textShortcutSave].click()
    XCTAssertTrue(sheet.waitForNonExistence(timeout: 5), "Save should dismiss the sheet")
    XCTAssertTrue(
      rowText(in: pane, reading: "you@example.com").waitForExistence(timeout: 5),
      "An edit should replace the row's text"
    )
    XCTAssertFalse(
      rowText(in: pane, reading: "me@example.com").exists,
      "An edit should not leave the old text behind"
    )

    rowText(in: pane, reading: "you@example.com").click()
    let deleting = openSheet(in: pane, via: UITestIdentifiers.textShortcutEdit)
    deleting.buttons[UITestIdentifiers.textShortcutDelete].click()
    XCTAssertTrue(deleting.waitForNonExistence(timeout: 5), "Delete should dismiss the sheet")
    XCTAssertTrue(
      rowText(in: pane, reading: "you@example.com").waitForNonExistence(timeout: 5),
      "Delete should remove the row"
    )
  }

  /// The − under the table removes the selected row, and is disabled with
  /// nothing selected — the Text Replacements idiom, no sheet involved.
  func testMinusRemovesSelectedShortcut() {
    let pane = openTextShortcutsPane()
    addShortcut(in: pane, trigger: "work email", expansion: "me@example.com")

    let remove = pane.buttons[UITestIdentifiers.textShortcutRemove]
    XCTAssertTrue(remove.waitForExistence(timeout: 5), "The − button should exist")
    XCTAssertFalse(remove.isEnabled, "− should be disabled with no row selected")
    let edit = pane.buttons[UITestIdentifiers.textShortcutEdit]
    XCTAssertFalse(edit.isEnabled)

    let row = rowText(in: pane, reading: "me@example.com")
    XCTAssertTrue(row.waitForExistence(timeout: 5), "A saved shortcut should appear in the table")
    row.click()
    XCTAssertTrue(edit.isEnabled)
    remove.click()
    XCTAssertTrue(row.waitForNonExistence(timeout: 5), "− should remove the selected row")
    XCTAssertFalse(edit.isEnabled)
  }

  /// A phrase the matcher can't tell from an existing one — differing only in
  /// case and separators — would be dropped by the store on save, so the sheet
  /// refuses it up front: Save stays disabled rather than silently losing it.
  func testDuplicatePhraseLeavesSaveDisabled() {
    let pane = openTextShortcutsPane()
    addShortcut(in: pane, trigger: "work email", expansion: "me@example.com")

    let sheet = openSheet(in: pane, via: UITestIdentifiers.textShortcutAdd)
    fill("Work-Email", into: UITestIdentifiers.textShortcutTrigger, in: sheet)
    fill("other@example.com", into: UITestIdentifiers.textShortcutExpansion, in: sheet)

    let save = sheet.buttons[UITestIdentifiers.textShortcutSave]
    XCTAssertFalse(save.isEnabled, "Save should stay disabled for a duplicate phrase")

    sheet.buttons[UITestIdentifiers.textShortcutCancel].click()
    XCTAssertTrue(sheet.waitForNonExistence(timeout: 5), "Cancel should dismiss the sheet")
    XCTAssertFalse(
      rowText(in: pane, reading: "other@example.com").exists,
      "A refused duplicate should not add a row"
    )
  }

  // MARK: - Key terms

  /// The key-terms field shares the pane. What's typed there is kept: leaving
  /// the pane and coming back finds it as it was left, not blank.
  func testKeyTermsPersistAcrossPanes() {
    let pane = openTextShortcutsPane()
    let field = pane.anyDescendant(identified: UITestIdentifiers.keyTermsField)
    XCTAssertTrue(field.waitForExistence(timeout: 10), "Key terms field not found")
    field.click()
    field.typeText("Kubernetes, Blurt")

    let reopened = selectSettingsTab(
      selectSettingsTab(pane, named: UITestIdentifiers.generalSettingsTab),
      named: UITestIdentifiers.vocabularySettingsTab
    )
    let again = reopened.anyDescendant(identified: UITestIdentifiers.keyTermsField)
    XCTAssertTrue(again.waitForExistence(timeout: 10), "Key terms field not found after switching panes")
    XCTAssertEqual(again.value as? String, "Kubernetes, Blurt", "Typed key terms should survive leaving the pane")
  }

  // MARK: - Helpers

  private func openTextShortcutsPane() -> XCUIElement {
    let settings = openSettingsWindow()
    return selectSettingsTab(settings, named: UITestIdentifiers.vocabularySettingsTab)
  }

  private func openSheet(in pane: XCUIElement, via identifier: String) -> XCUIElement {
    let button = pane.buttons[identifier]
    XCTAssertTrue(button.waitForExistence(timeout: 10), "Button \(identifier) not found")
    button.click()
    let sheet = pane.sheets.firstMatch
    XCTAssertTrue(sheet.waitForExistence(timeout: 5), "The shortcut sheet should open")
    return sheet
  }

  /// Opens a row's editor the way a user does: double-clicking it in the table.
  private func openSheet(in pane: XCUIElement, byDoubleClicking text: String) -> XCUIElement {
    let row = rowText(in: pane, reading: text)
    XCTAssertTrue(row.waitForExistence(timeout: 10), "Row \(text) not found")
    row.doubleClick()
    let sheet = pane.sheets.firstMatch
    XCTAssertTrue(sheet.waitForExistence(timeout: 5), "The shortcut sheet should open")
    return sheet
  }

  /// Adds one shortcut through the sheet, waiting on the sheet's disappearance
  /// for the reason on `connectValidKey` (`BlurtUITestCase+Windows`).
  private func addShortcut(in pane: XCUIElement, trigger: String, expansion: String) {
    let sheet = openSheet(in: pane, via: UITestIdentifiers.textShortcutAdd)
    fill(trigger, into: UITestIdentifiers.textShortcutTrigger, in: sheet)
    fill(expansion, into: UITestIdentifiers.textShortcutExpansion, in: sheet)
    sheet.buttons[UITestIdentifiers.textShortcutSave].click()
    XCTAssertTrue(sheet.waitForNonExistence(timeout: 5), "Save should dismiss the sheet")
  }

  /// A row's read-out. Each of the row's two cells is its own static text, and
  /// the subscript matches a SwiftUI `Text` by its string, which XCUITest
  /// carries in the element's value rather than its label (see
  /// `waitForLabel`) — so a label-only predicate never finds it.
  private func rowText(in pane: XCUIElement, reading text: String) -> XCUIElement {
    pane.staticTexts[text]
  }
}
