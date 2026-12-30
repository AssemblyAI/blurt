import XCTest

extension KeyboardResumeProbe {
  private func pressLockButton() {
    let selector = NSSelectorFromString("pressLockButton")
    XCTAssertTrue(XCUIDevice.shared.responds(to: selector), "XCUIDevice should support pressLockButton on Simulator")
    unsafe XCUIDevice.shared.perform(selector)
  }

  /// Triggers the real iOS Simulator Lock Screen via the side/power button,
  /// waits while locked, then wakes and unlocks back to the host app.
  private func lockAndUnlockPhone(lockedFor seconds: TimeInterval = 2.0) {
    pressLockButton()
    Thread.sleep(forTimeInterval: seconds)
    XCUIDevice.shared.press(.home)
    Thread.sleep(forTimeInterval: 0.6)
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    if springboard.otherElements["CoverSheet"].exists || springboard.staticTexts["Swipe up to unlock"].exists {
      let start = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.92))
      let end = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
      start.press(forDuration: 0.05, thenDragTo: end)
      Thread.sleep(forTimeInterval: 0.8)
    }
    app.activate()
  }

  func testPowerButtonLockAndUnlockSameFieldJoinsBothParts() throws {
    try launch(scripts: [
      .init(text: "Before lock."),
      .init(text: "After lock."),
    ])
    startRecording()

    lockAndUnlockPhone(lockedFor: 2.0)

    waitForAutoResume()
    finishAndWaitForIdle()

    XCTAssertEqual(fieldValue(), "Hello Before lock. After lock.")
    XCTAssertEqual(server?.wsRequestCount, 2)
  }

  func testPowerButtonLockAndUnlockUndoRemovesJoinedText() throws {
    try launch(scripts: [
      .init(text: "Part one."),
      .init(text: "Part two."),
    ])
    startRecording()

    lockAndUnlockPhone(lockedFor: 2.0)

    waitForAutoResume()
    finishAndWaitForIdle()
    XCTAssertEqual(fieldValue(), "Hello Part one. Part two.")

    let undo = app.buttons["blurt-undo"].firstMatch
    XCTAssertTrue(undo.waitForExistence(timeout: 4), "Undo dictation should appear after joined insertion")
    centerCoordinate(of: undo).tap()
    Thread.sleep(forTimeInterval: 0.5)
    XCTAssertEqual(fieldValue(), "Hello")
  }

  func testPowerButtonLockAfterQuietIdlePeriodJoinsBothParts() throws {
    try launch(scripts: [
      .init(text: "Before idle lock."),
      .init(text: "After idle lock."),
    ])
    startRecording(duration: 5.0)

    lockAndUnlockPhone(lockedFor: 3.0)

    waitForAutoResume()
    finishAndWaitForIdle()

    XCTAssertEqual(fieldValue(), "Hello Before idle lock. After idle lock.")
    XCTAssertEqual(server?.wsRequestCount, 2)
  }

  func testPowerButtonLockAndUnlockIntoDifferentAppStaysIdle() throws {
    try launch(
      scripts: [
        .init(text: "Saved before lock."),
        .init(text: "Should not record."),
      ],
      prefixes: "Safari check|Other"
    )
    startRecording()

    pressLockButton()
    Thread.sleep(forTimeInterval: 2.0)
    XCUIDevice.shared.press(.home)
    Thread.sleep(forTimeInterval: 0.6)

    let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
    safari.activate()
    Thread.sleep(forTimeInterval: 1.5)
    let address = safari.textFields["Address"].firstMatch
    if address.waitForExistence(timeout: 4) {
      address.tap()
      Thread.sleep(forTimeInterval: 1.5)
      let cancel = safari.buttons["Cancel dictation"].firstMatch
      XCTAssertFalse(cancel.exists, "Unlocking into Safari URL bar must not auto-resume dictation")
    }
    XCTAssertEqual(server?.wsRequestCount, 1)
  }

  func testCancelWhilePartOneStillTranscribingDropsPartOne() throws {
    try launch(scripts: [
      .init(text: "Slow cancelled part.", delaySeconds: 2.5),
      .init(text: "Second cancelled part."),
      .init(text: "Clean fresh."),
    ])
    startRecording()

    lockAndUnlockPhone(lockedFor: 0.5)
    waitForAutoResume(duration: 0.8)

    let cancel = app.buttons["Cancel dictation"].firstMatch
    XCTAssertTrue(cancel.waitForExistence(timeout: 3))
    centerCoordinate(of: cancel).tap()
    XCTAssertTrue(micKey(labelled: "Start dictation").waitForExistence(timeout: 5))
    Thread.sleep(forTimeInterval: 2.6)
    XCTAssertEqual(fieldValue(), "Hello")

    startRecording()
    finishAndWaitForIdle()
    let finalText = fieldValue()
    XCTAssertFalse(finalText.contains("Slow cancelled part."), "Cancelled Part 1 must not leak into later dictation")
    XCTAssertTrue(
      finalText == "Hello Clean fresh." || finalText == "Hello Second cancelled part.",
      "Got: \(finalText)"
    )
  }

  func testWebSocketDropOnBackgroundRecoversViaHTTPFallback() throws {
    try launch(scripts: [
      .init(text: "Unused", closeWebSocketCode: 1_001, httpFallbackText: "Recovered via HTTP."),
      .init(text: "Second part."),
    ])
    startRecording()

    XCUIDevice.shared.press(.home)
    Thread.sleep(forTimeInterval: 1.8)
    app.activate()

    waitForAutoResume()
    finishAndWaitForIdle()

    XCTAssertEqual(server?.httpFallbackCount, 1, "Interrupted preview WebSocket should fall back to HTTP")
    XCTAssertEqual(fieldValue(), "Hello Recovered via HTTP. Second part.")
  }

  func testSlowPartOneAwaitedAcrossRecreatedController() throws {
    try launch(scripts: [
      .init(text: "Slow first part.", delaySeconds: 2.2),
      .init(text: "Fast second part."),
    ])
    startRecording()

    XCUIDevice.shared.press(.home)
    Thread.sleep(forTimeInterval: 0.6)
    app.activate()

    waitForAutoResume(duration: 0.6)
    finishAndWaitForIdle()

    XCTAssertEqual(fieldValue(), "Hello Slow first part. Fast second part.")
  }
}
