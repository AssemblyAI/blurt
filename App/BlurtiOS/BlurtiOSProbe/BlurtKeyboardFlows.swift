import XCTest

/// The real keyboard, used: the extension in its own process over a field in
/// the app, driven through its flows — letters, the keyboard menu and Start,
/// letters typing into the field, the
/// key-term field opening and closing, the mic starting and stopping a
/// dictation while the app listens, and the ways a keyboard comes back. One
/// run per face (`TEST_RUNNER_BLURT_PROBE_ARGS`); every step prints a FLOW
/// line and attaches a screenshot, and `scripts/ios-keyboard-flows.sh` runs
/// both faces and collects them.
@MainActor
final class BlurtKeyboardFlows: XCTestCase {
  // The flows in `BlurtKeyboardFlows+Case.swift` launch the app again, so it can't be private.
  // swiftlint:disable:next test_case_accessibility
  var app = XCUIApplication()
  // The screenshot counter `shot` (in `BlurtKeyboardFlows+Helpers.swift`) numbers by.
  // swiftlint:disable:next test_case_accessibility
  var shots = 0

  func testFlows() {
    continueAfterFailure = true
    let arguments =
      ProcessInfo.processInfo.environment["BLURT_PROBE_ARGS"]?.split(separator: " ").map(String.init) ?? ["light"]
    app = XCUIApplication()
    // The app listens from launch, so the keyboard's mic key is live.
    app.launchArguments =
      ["-BlurtProbeField"] + arguments + ["-BlurtStartListening", "-BlurtProbeResetTerms", "-BlurtProbeText", "Rizz"]
    // A simulator with no key in its Keychain can't open the window: the key
    // the script was given (TEST_RUNNER_BLURT_DEBUG_API_KEY) goes to the app.
    if let key = ProcessInfo.processInfo.environment["BLURT_DEBUG_API_KEY"], !key.isEmpty {
      app.launchEnvironment["BLURT_DEBUG_API_KEY"] = key
    }
    app.launch()
    KeyboardMeasure.bringUpBlurt(app)
    Thread.sleep(forTimeInterval: 1.5)
    shot("up")
    let mic = micKey()
    check(mic.exists, "mic key present (\(mic.label))")
    // "Finish dictation" is hands-free already recording: ready too.
    check(mic.label != "Open Blurt", "mic key ready: the app is listening (\(mic.label))")
    checkDrawn(mic, "on appearance")
    if mic.exists { checkPlacement(mic: mic) }
    menuFlow()
    typingFlow()
    selectionFlow(app.textFields.firstMatch)
    termFlow()
    dictationFlow()
    switchAwayAndBack()
  }

  private func menuFlow() {
    let menu = app.buttons["Keyboard menu"].firstMatch
    guard menu.exists else {
      return
    }
    let frame = menu.frame
    // Exercise padding outside the visible circle. A correct accessibility
    // frame alone does not prove the keyboard host delivers these taps.
    menu.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5)).tap()
    let close = app.buttons["Close menu"].firstMatch
    guard close.waitForExistence(timeout: 3) else {
      XCTFail("The menu needs a close button")
      return
    }
    shot("menu")
    check(!letterKey("q").exists && !micKey().exists, "menu replaces typing and dictation controls")
    check(close.frame.contains(CGPoint(x: frame.midX, y: frame.midY)), "close stays under the same finger")
    close.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.94)).tap()
    check(menu.waitForExistence(timeout: 3) && letterKey("q").exists, "close restores typing")
  }

  private func checkPlacement(mic: XCUIElement) {
    let menu = app.buttons["Keyboard menu"].firstMatch
    let letter = letterKey("q")
    check(menu.exists && letter.exists, "menu and letter row present")
    guard menu.exists, letter.exists else {
      return
    }
    check(mic.frame.minX > menu.frame.maxX, "Start is to the right of the menu")
    check(mic.frame.maxY <= letter.frame.minY + 1, "Start sits above the letter row")
    check(mic.frame.height >= 44 && mic.frame.width >= 100, "Start has a large touch target")
    check(menu.frame.height >= 50 && menu.frame.width >= 62, "the menu has a full touch target")
  }
}

// MARK: - Flows

extension BlurtKeyboardFlows {
  private func typingFlow() {
    let q = letterKey("q")
    check(q.exists, "letter keys present")
    q.tap()
    letterKey("q").tap()
    let field = app.textFields.firstMatch
    check(
      (field.value as? String)?.lowercased().contains("qq") == true,
      "letters type into the field (\(field.value ?? "-"))"
    )
    check(app.keys["space"].exists, "space present")
    shot("typed")
  }

  /// Highlight the word in the field: a chip appears next to the menu, one
  /// tap adds it, and the chip then says Blurt has it.
  private func selectionFlow(_ field: XCUIElement) {
    // Double-tap the word itself — it sits at the field's leading edge — not
    // the field's empty middle, and once more after a beat if the highlight
    // didn't take the first time (a shot of the miss says why).
    // Either face of the chip: the word to add, or — were the list not reset —
    // the word Blurt already knows.
    let chip = app.buttons["blurt-add-selected"].firstMatch
    for attempt in 1...2 where !chip.exists {
      field.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.5)).doubleTap()
      if chip.waitForExistence(timeout: 3) { break }
      shot("select-miss-\(attempt)")
    }
    let label = chip.exists ? chip.label : "-"
    check(chip.exists, "highlighting a word shows the chip (\(label))")
    shot("selected")
    let menu = app.buttons["Keyboard menu"]
    let mic = micKey()
    if label == "Add to Dictionary", let word = chip.value as? String {
      chip.tap()
      let known = app.descendants(matching: .any)
        .matching(NSPredicate(format: "label == %@", "“\(word)” is in the Blurt dictionary")).firstMatch
      // The check shows for 1.2 s; XCUITest's snapshot of another process
      // can miss it, so the proof of the add is below: the word re-selected
      // is a word Blurt knows.
      if known.waitForExistence(timeout: 2) { shot("added") }
      check(chip.waitForNonExistence(timeout: 4), "the chip clears even if the selection remains")
      check(mic.exists && mic.label != "Open Blurt", "the mic is still the mic after adding (\(mic.label))")
      shot("after-add")
      // Cleared and highlighted again: Blurt knows the word now, and a tap on
      // that chip dismisses the suggestion.
      field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
      Thread.sleep(forTimeInterval: 0.5)
      field.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.5)).doubleTap()
      check(known.waitForExistence(timeout: 4), "one tap added “\(word)”: highlighted again, the chip knows it")
      shot("known")
      if known.exists {
        known.tap()
        check(known.waitForNonExistence(timeout: 3), "a tap dismisses the known chip")
      }
    } else if chip.exists {
      check(false, "the word was already a key term before this run (\(label)) — the list was not reset")
    }
    // Clear the highlight, cursor at the end, so typing appends rather than
    // replaces; the menu is there either way.
    field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
    check(menu.waitForExistence(timeout: 3), "the menu present once the highlight is cleared")
    Thread.sleep(forTimeInterval: 0.5)
  }

  private func termFlow() {
    app.buttons["Keyboard menu"].tap()
    let add = app.buttons["Add Key Term"]
    check(add.waitForExistence(timeout: 3), "the keyboard menu offers key terms")
    guard add.exists else {
      return
    }
    add.tap()
    let cancel = app.buttons["Cancel"]
    check(cancel.waitForExistence(timeout: 3), "Add Key Term opens the field")
    check(letterKey("q").exists, "the keys stay up for the term")
    let field = app.textFields.firstMatch
    let hostBefore = field.value as? String
    letterKey("r").tap()
    letterKey("i").tap()
    shot("term")
    let save = app.buttons["Save the key term"]
    check(save.exists && save.isEnabled, "save enabled after typing")
    check(
      (field.value as? String) == hostBefore,
      "the term's letters went to the field in the bar, not the host (\(field.value ?? "-"))"
    )
    cancel.tap()
    check(micKey().waitForExistence(timeout: 3), "cancel returns to the bar")
  }

  private func dictationFlow() {
    let mic = micKey()
    guard mic.exists else {
      return
    }
    if mic.label == "Open Blurt" {
      check(false, "mic not ready: the app is not listening (\(mic.label))")
      return
    }
    let start = mic.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    let center = app.coordinate(withNormalizedOffset: .zero).withOffset(
      CGVector(dx: start.screenPoint.x - app.frame.minX, dy: start.screenPoint.y - app.frame.minY)
    )
    center.tap()
    let stop = micKey(labelled: "Finish dictation")
    check(stop.waitForExistence(timeout: 4), "a tap starts a dictation (recording)")
    Thread.sleep(forTimeInterval: 1.5)
    shot("recording")
    if stop.exists {
      check(stop.frame.contains(center.screenPoint), "Finish includes the original Start center")
      center.tap()
    }
    let back = micKey(labelled: "Start dictation")
    check(back.waitForExistence(timeout: 12), "a second tap stops it and the key settles")
    shot("settled")
    // Hold to talk: the press starts, the lift stops.
    micKey().press(forDuration: 1.5)
    check(app.buttons["Finish dictation"].waitForNonExistence(timeout: 4), "a lift leaves recording")
    check(
      micKey(labelled: "Start dictation").waitForExistence(timeout: 12),
      "a hold's lift stops it (\(micKey().label))"
    )
    shot("held")
  }
}
