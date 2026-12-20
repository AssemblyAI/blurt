import XCTest

/// The real keyboard, used: the extension in its own process over a field in
/// the app, driven through its flows — letters, the keyboard menu and mic,
/// typing and dictation while the app listens, and the ways a keyboard comes back. One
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

  func testAccessorySpacing() {
    app = KeyboardMeasure.launch(face: "dark", arguments: ["-BlurtUITestKey", "-BlurtProbeAccessory"])
    KeyboardMeasure.bringUpBlurt(app)
    let accessory = app.staticTexts["probe-accessory"]
    XCTAssertTrue(accessory.waitForExistence(timeout: 5))
    let edge = accessory.frame.maxY
    XCTAssertGreaterThan(edge, app.frame.midY)
    let menu = app.buttons["Keyboard menu"].firstMatch
    let mic = micKey()
    checkPlacement(mic: mic)
    for button in [menu, mic] {
      XCTAssertGreaterThanOrEqual(button.frame.minY - edge, 6)
    }
    menu.tap()
    let close = app.buttons["Close menu"].firstMatch
    XCTAssertTrue(close.waitForExistence(timeout: 3))
    XCTAssertGreaterThanOrEqual(close.frame.minY - edge, 6)
  }

  func testFlows() {
    continueAfterFailure = true
    let arguments =
      ProcessInfo.processInfo.environment["BLURT_PROBE_ARGS"]?.split(separator: " ").map(String.init) ?? ["light"]
    app = XCUIApplication()
    // The app listens from launch, so the keyboard's mic key is live.
    app.launchArguments =
      ["-BlurtProbeField"] + arguments + ["-BlurtStartListening", "-BlurtProbeText", "Rizz"]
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
    for label in ["Words", "Settings"] {
      check(app.buttons["blurt-menu-\(label)"].exists, "menu links to \(label)")
    }
    check(!app.buttons["Add Key Term"].exists, "key terms are managed in Words")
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
    check(mic.frame.minX > menu.frame.maxX, "the mic is to the right of the menu")
    check(mic.frame.maxY <= letter.frame.minY + 1, "the mic sits above the letter row")
    XCTAssertEqual(mic.frame.size, CGSize(width: 44, height: 44))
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

  private func dictationFlow() {
    let mic = micKey()
    guard mic.exists else {
      return
    }
    if mic.label == "Open Blurt" {
      check(false, "mic not ready: the app is not listening (\(mic.label))")
      return
    }
    let initial = mic.frame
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
      XCTAssertEqual(stop.frame, initial)
      checkDrawn(stop, "while recording")
      center.tap()
    }
    let back = micKey(labelled: "Start dictation")
    check(back.waitForExistence(timeout: 12), "a second tap stops it and the key settles")
    XCTAssertEqual(back.frame, initial)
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
