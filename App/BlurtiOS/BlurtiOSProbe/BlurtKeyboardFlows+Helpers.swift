import XCTest

// MARK: - Helpers
//
// The keys, the checks and the screenshots every flow is written in, in
// `BlurtKeyboardFlows.swift` and its other extensions alike.

extension BlurtKeyboardFlows {
  /// Identify the toolbar control separately from the system dictation button.
  func micKey() -> XCUIElement {
    KeyboardMeasure.blurtMark(app)
  }

  func micKey(labelled label: String) -> XCUIElement {
    app.buttons.matching(NSPredicate(format: "identifier == %@ AND label == %@", "blurt-mic", label)).firstMatch
  }

  /// A letter key, in either case.
  func letterKey(_ letter: String) -> XCUIElement {
    app.keys.matching(NSPredicate(format: "label ==[c] %@", letter)).firstMatch
  }

  func check(_ condition: Bool, _ what: String) {
    print("FLOW-\(condition ? "OK" : "FAIL"): \(what)")
    XCTAssertTrue(condition, what)
  }

  /// The mic key's pixels are there — a key with nothing drawn in it is the
  /// failure the frame checks cannot see.
  func checkDrawn(_ mic: XCUIElement, _ when: String) {
    let symbol = mic.label == "Finish dictation" ? "checkmark" : "mic.fill"
    check(mic.images[symbol].exists, "the key shows \(symbol) \(when)")
    // iOS can leave its hidden dictation button in the accessibility tree as disabled.
    let systemMic = app.buttons["dictation"].firstMatch
    check(!systemMic.exists || !systemMic.isEnabled, "iOS leaves dictation to Blurt \(when)")
    let ink = MicPixels.ink(app, mic: mic) ?? 0
    check(ink > MicPixels.drawnThreshold, "the mic is drawn \(when) (ink \(ink))")
  }

  func shot(_ name: String) {
    shots += 1
    let attachment = XCTAttachment(screenshot: app.screenshot())
    let number = shots < 10 ? "0\(shots)" : "\(shots)"
    attachment.name = "flow-\(number)-\(name).png"
    attachment.lifetime = .keepAlways
    add(attachment)
  }
}
