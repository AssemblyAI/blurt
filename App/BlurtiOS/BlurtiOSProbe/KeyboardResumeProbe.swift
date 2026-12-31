import XCTest

/// End-to-end simulator tests exercising the real `BlurtKeyboard` extension
/// process, real WebKit microphone capture, real `AssemblyAITranscriber`
/// WebSocket + HTTP fallback, real App Group `PausedDictation` / `KeyboardResults`,
/// and real UIKit `documentIdentifier` rotation across backgrounding and dismissal.
@MainActor
final class KeyboardResumeProbe: XCTestCase {
  // swiftlint:disable:next test_case_accessibility - shared with KeyboardResumeProbe+Lock.swift
  var app = XCUIApplication()
  // swiftlint:disable:next test_case_accessibility - shared with KeyboardResumeProbe+Lock.swift
  var server: MockDictationServer?

  func testBackgroundAndReturnSameFieldJoinsBothParts() throws {
    try launch(scripts: [
      .init(text: "First part."),
      .init(text: "Second part."),
    ])
    startRecording()

    XCUIDevice.shared.press(.home)
    Thread.sleep(forTimeInterval: 1.5)
    app.activate()

    waitForAutoResume()
    finishAndWaitForIdle()

    XCTAssertEqual(fieldValue(), "Hello First part. Second part.")
    XCTAssertEqual(server?.wsRequestCount, 2)
  }

  func testBackgroundAndReturnEmptyFieldJoinsBothParts() throws {
    try launch(
      scripts: [
        .init(text: "First part."),
        .init(text: "Second part."),
      ],
      prefixes: "|Other"
    )
    startRecording()

    XCUIDevice.shared.press(.home)
    Thread.sleep(forTimeInterval: 1.5)
    app.activate()

    waitForAutoResume()
    finishAndWaitForIdle()

    XCTAssertEqual(fieldValue(), "First part. Second part.")
  }

  func testBackgroundAndReturnMultilineTextViewJoinsBothParts() throws {
    try launch(
      scripts: [
        .init(text: "First part."),
        .init(text: "Second part."),
      ],
      prefixes: "Draft:|Other",
      extraArgs: ["-BlurtProbeMultiline"]
    )
    startRecording()

    XCUIDevice.shared.press(.home)
    Thread.sleep(forTimeInterval: 1.5)
    app.activate()

    waitForAutoResume()
    finishAndWaitForIdle()

    XCTAssertEqual(fieldValue(multiline: true), "Draft: First part. Second part.")
  }

  func testDoubleBackgroundJoinsThreeParts() throws {
    try launch(scripts: [
      .init(text: "First part."),
      .init(text: "Second part."),
      .init(text: "Third part."),
    ])
    startRecording()

    XCUIDevice.shared.press(.home)
    Thread.sleep(forTimeInterval: 1.5)
    app.activate()
    waitForAutoResume()

    XCUIDevice.shared.press(.home)
    Thread.sleep(forTimeInterval: 1.5)
    app.activate()
    waitForAutoResume()

    finishAndWaitForIdle()
    XCTAssertEqual(fieldValue(), "Hello First part. Second part. Third part.")
    XCTAssertEqual(server?.wsRequestCount, 3)
  }

  func testDismissAndReopenSameFieldJoinsBothParts() throws {
    try launch(scripts: [
      .init(text: "First part."),
      .init(text: "Second part."),
    ])
    startRecording()

    app.buttons["probe-dismiss"].tap()
    Thread.sleep(forTimeInterval: 1.2)
    app.textFields["probe-field"].tap()

    waitForAutoResume()
    finishAndWaitForIdle()

    XCTAssertEqual(fieldValue(), "Hello First part. Second part.")
  }

  func testDifferentFieldAfterDismissStaysIdle() throws {
    try launch(
      scripts: [
        .init(text: "First part."),
        .init(text: "Should not run."),
      ],
      prefixes: "Dismiss other|Second field"
    )
    startRecording()

    app.buttons["probe-dismiss"].tap()
    Thread.sleep(forTimeInterval: 1.2)
    app.buttons["probe-next"].tap()
    Thread.sleep(forTimeInterval: 1.5)

    XCTAssertTrue(micKey(labelled: "Start dictation").waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["Cancel dictation"].firstMatch.exists)
    XCTAssertEqual(fieldValue(), "Second field")
    XCTAssertEqual(server?.wsRequestCount, 1)
  }

  func testCancelAfterResumeDropsEarlierPart() throws {
    try launch(scripts: [
      .init(text: "First part."),
      .init(text: "Cancelled part."),
      .init(text: "Fresh dictation."),
    ])
    startRecording()

    XCUIDevice.shared.press(.home)
    Thread.sleep(forTimeInterval: 1.5)
    app.activate()
    waitForAutoResume()

    let cancel = app.buttons["Cancel dictation"].firstMatch
    XCTAssertTrue(cancel.waitForExistence(timeout: 3))
    centerCoordinate(of: cancel).tap()
    XCTAssertTrue(micKey(labelled: "Start dictation").waitForExistence(timeout: 5))
    XCTAssertEqual(fieldValue(), "Hello")

    startRecording()
    finishAndWaitForIdle()
    XCTAssertEqual(fieldValue(), "Hello Fresh dictation.")
  }
}

extension KeyboardResumeProbe {
  func centerCoordinate(of element: XCUIElement) -> XCUICoordinate {
    KeyboardMeasure.centerCoordinate(of: element, in: app)
  }

  func micKey(labelled label: String? = nil) -> XCUIElement {
    if let label {
      return app.buttons.matching(
        NSPredicate(format: "identifier == %@ AND label == %@", "blurt-mic", label)
      ).firstMatch
    }
    return KeyboardMeasure.blurtMark(app)
  }

  func launch(
    scripts: [MockDictationServer.Script],
    prefixes: String = "Hello|Second field",
    extraArgs: [String] = []
  ) throws {
    continueAfterFailure = false
    let mock = try MockDictationServer.start(scripts: scripts)
    server = mock
    addTeardownBlock { mock.stop() }
    app = XCUIApplication()
    app.launchArguments = ["-BlurtProbeField", "light", "-BlurtProbePrefixes", prefixes] + extraArgs
    app.launchEnvironment["BLURT_DEBUG_API_KEY"] = "sim-probe-key"
    app.launchEnvironment["BLURT_DEBUG_DICTATION_ORIGIN"] = mock.origin
    app.launch()
    KeyboardMeasure.bringUpBlurt(app)
    let idle = micKey(labelled: "Start dictation")
    XCTAssertTrue(idle.waitForExistence(timeout: 6), "Blurt keyboard should open idle and ready")
    Thread.sleep(forTimeInterval: 1.0)
  }

  func startRecording(duration: TimeInterval = 0.9) {
    let mic = micKey(labelled: "Start dictation")
    XCTAssertTrue(mic.waitForExistence(timeout: 5), "Mic should be idle before starting")
    centerCoordinate(of: mic).tap()
    let stop = micKey(labelled: "Finish dictation")
    XCTAssertTrue(stop.waitForExistence(timeout: 6), "Mic tap should enter recording phase")
    Thread.sleep(forTimeInterval: duration)
  }

  func waitForAutoResume(duration: TimeInterval = 0.9) {
    let stop = micKey(labelled: "Finish dictation")
    XCTAssertTrue(stop.waitForExistence(timeout: 8), "Keyboard should auto-resume recording without a tap")
    Thread.sleep(forTimeInterval: duration)
  }

  func finishAndWaitForIdle() {
    let stop = micKey(labelled: "Finish dictation")
    XCTAssertTrue(stop.waitForExistence(timeout: 4), "Checkmark should be visible while recording")
    centerCoordinate(of: stop).tap()
    XCTAssertTrue(micKey(labelled: "Start dictation").waitForExistence(timeout: 10), "Keyboard should settle to idle")
  }

  func fieldValue(multiline: Bool = false) -> String {
    let element = multiline ? app.textViews["probe-field"] : app.textFields["probe-field"]
    return (element.value as? String) ?? ""
  }
}
