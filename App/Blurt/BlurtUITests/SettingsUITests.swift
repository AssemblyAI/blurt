import XCTest

/// Drives the Settings window: the microphone and sound-cue pickers, the Styles
/// pane's enhanced-transcripts switch, and the Advanced pane. (The API-key sheet
/// is in `APIKeySheetUITests`, the Keys tab in `KeysAndReadAloudUITests`, the
/// Read Aloud tab in `ReadAloudSettingsUITests`, the Vocabulary pane in
/// `TextShortcutsUITests`.)
final class SettingsUITests: BlurtUITestCase {
  /// The microphone picker exists and defaults to following the system input.
  /// Only the first option is asserted: the rest of the menu lists whatever
  /// input devices the machine happens to have (a CI runner may have none), and
  /// the parenthetical default-device name varies with it — so the assertion is
  /// a prefix, and nothing here opens the menu or pins a device.
  func testMicrophonePickerDefaultsToSystemInput() {
    let settings = openSettingsWindow()

    let picker = settings.popUpButtons[UITestIdentifiers.micPicker]
    XCTAssertTrue(picker.waitForExistence(timeout: 10), "Microphone picker not found")
    let value = picker.value as? String ?? ""
    XCTAssertTrue(
      value.hasPrefix("Same as system"),
      "The picker should start on the system default (got: \(value))"
    )
  }

  /// The sound-cue picker changes the persisted selection. Selecting "None"
  /// works regardless of the runner's persisted starting value. The sounds
  /// are their own pane, so switch to it first.
  func testSoundPickerChangesSelection() {
    let settings = selectSettingsTab(openSettingsWindow(), named: UITestIdentifiers.soundsSettingsTab)

    let identifier = UITestIdentifiers.keySoundPicker(54)
    let picker = settings.popUpButtons[identifier]
    XCTAssertTrue(picker.waitForExistence(timeout: 10), "Sound picker not found")
    let preview = settings.buttons[UITestIdentifiers.previewButton(for: identifier)]
    XCTAssertTrue(preview.isEnabled)
    picker.click()
    app.menuItems["None"].click()

    XCTAssertEqual(picker.value as? String, "None", "Choosing None should stick as the selection")
    XCTAssertTrue(preview.wait(for: \.isEnabled, toEqual: false, timeout: 5))
  }

  func testSoundsExplainsHowToAssignTheFirstKey() {
    let harness = readyHarness()
    for key in ["right ⌘", "left ⌥"] {
      bind(key, with: UITestIdentifiers.harnessSetOff, in: harness)
    }
    let sounds = selectSettingsTab(openSettingsWindow(), named: UITestIdentifiers.soundsSettingsTab)
    let message = sounds.anyDescendant(identified: UITestIdentifiers.noSoundKeys)
    XCTAssertTrue(message.waitForExistence(timeout: 5))
    XCTAssertFalse(sounds.popUpButtons[UITestIdentifiers.keySoundPicker(54)].exists)
  }

  /// A wide profile name must leave both pop-ups reachable. In Sounds the
  /// profile distinguishes this row from the ordinary Dictate key.
  func testStyleNameFollowsTheKeyToSounds() {
    let name = String(repeating: "W", count: 24)
    addStyle(named: name, instructions: "Keep it short.", in: openSettingsWindow())
    let styles = app.windows[UITestIdentifiers.stylesSettingsTab]
    let keys = selectSettingsTab(styles, named: UITestIdentifiers.keysSettingsTab)
    let title = "Dictate: \(name)"
    let picker = keys.popUpButtons[UITestIdentifiers.actionKeyPicker(title)]
    XCTAssertTrue(picker.waitForExistence(timeout: 5))
    picker.click()
    picker.menuItems["Right Option"].click()

    let sounds = selectSettingsTab(keys, named: UITestIdentifiers.soundsSettingsTab)
    XCTAssertTrue(sounds.staticTexts[title].waitForExistence(timeout: 5))
    let sound = sounds.popUpButtons[UITestIdentifiers.keySoundPicker(61)]
    XCTAssertTrue(sound.isHittable)
    XCTAssertTrue(sounds.frame.contains(sound.frame))
  }

  /// Pausing music is a switch on the Advanced pane, off by default — turning
  /// it on is what asks for the Automation permission — and on with a click.
  func testMediaPauseIsASwitchThatDefaultsOff() {
    let advanced = selectSettingsTab(openSettingsWindow(), named: UITestIdentifiers.advancedSettingsTab)
    let toggle = advanced.anyDescendant(identified: UITestIdentifiers.pauseMediaToggle)
    XCTAssertTrue(toggle.waitForExistence(timeout: 10), "Pause-music toggle not found")
    XCTAssertEqual("\(toggle.value ?? "")", "0", "Pausing music should default OFF")
    toggle.click()
    let on = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 1"), object: toggle)
    XCTAssertEqual(XCTWaiter.wait(for: [on], timeout: 10), .completed, "Clicking should turn pausing music on")
  }

  /// Developer mode starts off (the UI-test launch resets persisted settings)
  /// and a click switches it on, growing the row that shows the logs — which
  /// goes again when it's switched off. Matched by identifier rather than
  /// element type so the test doesn't care whether AppKit exposes the SwiftUI
  /// switch as a switch or a checkbox. The toggle lives on the Advanced pane, so
  /// switch to that tab first. (Show in Finder isn't clicked: it opens Finder.)
  func testDeveloperModeTogglesOnAndShowsTheLogsRow() {
    let settings = openSettingsWindow()
    let advanced = selectSettingsTab(settings, named: UITestIdentifiers.advancedSettingsTab)

    let toggle = advanced.anyDescendant(identified: UITestIdentifiers.developerToggle)
    XCTAssertTrue(toggle.waitForExistence(timeout: 10), "Developer mode toggle not found")
    XCTAssertEqual("\(toggle.value ?? "")", "0", "Developer mode should start switched off")
    let showLogs = advanced.anyDescendant(identified: UITestIdentifiers.developerShowLogs)
    XCTAssertFalse(showLogs.exists, "With developer mode off there are no logs to show")

    toggle.click()

    XCTAssertEqual("\(toggle.value ?? "")", "1", "Clicking should switch developer mode on")
    XCTAssertTrue(showLogs.waitForExistence(timeout: 5), "Developer mode should offer to show its logs")
    // The log paths push Reset below the fold. Scrolling the window can
    // target its title bar, so send the gesture to the form itself.
    advanced.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -500)
    let reset = advanced.buttons[UITestIdentifiers.installReset]
    XCTAssertTrue(
      reset.wait(for: \.isHittable, toEqual: true, timeout: 5),
      "Scrolling Advanced should bring Reset into reach with developer logs expanded"
    )

    toggle.click()
    XCTAssertTrue(showLogs.waitForNonExistence(timeout: 5), "Switching off should remove the logs row")
  }

  /// Enhanced transcripts start on, with the dictation mode on Smart. The mode
  /// and the styles only shape the enhanced rewrite, so switching it off
  /// disables both, and switching it back on re-enables them.
  func testEnhancedTranscriptsSwitchGatesModeAndStyles() {
    let styles = selectSettingsTab(openSettingsWindow(), named: UITestIdentifiers.stylesSettingsTab)
    let enhanced = styles.anyDescendant(identified: UITestIdentifiers.enhancedTranscriptsToggle)
    XCTAssertTrue(enhanced.waitForExistence(timeout: 10), "Enhanced transcripts toggle not found")
    XCTAssertEqual("\(enhanced.value ?? "")", "1", "Enhanced transcripts should default ON")
    let mode = styles.popUpButtons[UITestIdentifiers.rewriteModePicker]
    let add = styles.buttons[UITestIdentifiers.styleProfileAdd]
    XCTAssertTrue(mode.waitForExistence(timeout: 5), "Dictation mode picker not found")
    XCTAssertEqual(mode.value as? String, "Smart", "Dictation mode should default to Smart")
    XCTAssertTrue(mode.isEnabled)
    XCTAssertTrue(add.isEnabled)

    enhanced.click()
    XCTAssertTrue(mode.wait(for: \.isEnabled, toEqual: false, timeout: 5), "Switching off should disable the mode")
    XCTAssertFalse(add.isEnabled, "Switching off should disable adding a style")

    let keys = selectSettingsTab(styles, named: UITestIdentifiers.keysSettingsTab)
    XCTAssertTrue(keys.staticTexts[UITestIdentifiers.disabledStyleKeys].waitForExistence(timeout: 5))
    XCTAssertFalse(keys.popUpButtons[UITestIdentifiers.actionKeyPicker("Dictate: No custom style")].isEnabled)
    let reopened = selectSettingsTab(keys, named: UITestIdentifiers.stylesSettingsTab)
    reopened.anyDescendant(identified: UITestIdentifiers.enhancedTranscriptsToggle).click()
    XCTAssertTrue(mode.wait(for: \.isEnabled, toEqual: true, timeout: 5), "Switching on should re-enable the mode")
    XCTAssertTrue(add.isEnabled, "Switching on should re-enable adding a style")
  }

  /// UI-test builds are debug builds, which never start the Sparkle updater (a
  /// dev build must not overwrite itself with the release the appcast
  /// describes). The Updates section still renders, with its controls disabled
  /// rather than offering a check that could never run.
  func testUpdateControlsAreDisabledInDebugBuilds() {
    let settings = openSettingsWindow()
    let advanced = selectSettingsTab(settings, named: UITestIdentifiers.advancedSettingsTab)

    let button = advanced.anyDescendant(identified: UITestIdentifiers.updateCheck)
    XCTAssertTrue(button.waitForExistence(timeout: 10), "Check for Updates button not found")
    XCTAssertFalse(button.isEnabled, "A debug build's updater never starts, so the check is disabled")

    let autoCheck = advanced.anyDescendant(identified: UITestIdentifiers.updateAutoCheck)
    XCTAssertTrue(autoCheck.waitForExistence(timeout: 10), "Automatic-check toggle not found")
    XCTAssertFalse(autoCheck.isEnabled, "A debug build's update preferences are disabled")
  }

  /// The Advanced pane's reset button asks first, and dismissing the
  /// confirmation leaves the install exactly as it was.
  ///
  /// Everything happens on the Advanced pane, against the pause-music switch
  /// — one of the settings `PersistedSettings.resetAll` clears — so "nothing was
  /// reset" is observable without switching tabs or opening the API-key sheet.
  ///
  /// The *confirming* path is deliberately not exercised: it revokes the app's
  /// TCC grants and restarts Blurt, so an automated click of it would take the
  /// runner's machine (and the rest of the suite) with it. What a confirmed
  /// reset does is covered where it lives, over doubles — the engine's
  /// `InstallResetTests`.
  func testResetAsksBeforeDoingAnything() {
    let settings = openSettingsWindow()
    let advanced = selectSettingsTab(settings, named: UITestIdentifiers.advancedSettingsTab)

    // Switch on a setting the sweep would clear, so a reset that ran anyway is
    // visible in the same pane. (The UI-test launch resets persisted settings,
    // so this starts off.)
    let setting = advanced.anyDescendant(identified: UITestIdentifiers.pauseMediaToggle)
    XCTAssertTrue(setting.waitForExistence(timeout: 10), "Pause music toggle not found")
    setting.click()
    let on = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 1"), object: setting)
    XCTAssertEqual(XCTWaiter.wait(for: [on], timeout: 10), .completed, "Clicking should switch Pause music on")

    let reset = advanced.anyDescendant(identified: UITestIdentifiers.installReset)
    XCTAssertTrue(reset.waitForExistence(timeout: 10), "Reset button not found")
    reset.click()

    // Queried off `app`, not off the settings window: a SwiftUI `.alert` isn't
    // necessarily a sheet of the window it was declared in, so the confirmation
    // is identified by the words on it wherever AppKit chose to put it.
    let confirmationTitle = app.staticTexts["Reset Blurt?"]
    XCTAssertTrue(
      confirmationTitle.waitForExistence(timeout: 10),
      "Reset should ask for confirmation rather than acting on the click"
    )

    // Every button query below is scoped to the alert rather than to `app`:
    // the runner mirrors an alert's buttons into a simulated Touch Bar, so an
    // app-level "Cancel" matches twice and resolves to the Touch Bar copy,
    // which XCUITest refuses to click ("cannot be called with Touch Bar
    // elements"). AppKit decides whether a SwiftUI alert is a sheet on its
    // window or a free-standing dialog, so accept either.
    guard let confirmation = [app.sheets.firstMatch, app.dialogs.firstMatch].first(where: \.exists)
    else {
      // Dump the tree rather than just failing: which element the alert is, is
      // the one thing this test can't find out from a red CI run.
      XCTFail("The confirmation is neither a sheet nor a dialog:\n\(app.debugDescription)")
      return
    }
    XCTAssertTrue(
      confirmation.buttons["Reset and Restart"].exists,
      "The confirmation should say that Blurt restarts when the reset finishes"
    )

    confirmation.buttons["Cancel"].click()

    XCTAssertTrue(
      confirmationTitle.waitForNonExistence(timeout: 5), "Cancel should dismiss the confirmation"
    )
    XCTAssertEqual(
      "\(setting.value ?? "")",
      "1",
      "Cancelling the confirmation should leave the settings alone"
    )
  }
}
