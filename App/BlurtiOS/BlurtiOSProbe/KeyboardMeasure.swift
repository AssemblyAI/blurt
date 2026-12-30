import XCTest

/// What the two geometry probes share: the keys on screen as a JSON record
/// — every key's frame by its name, the window's frame, whatever else sits
/// in the keyboard — attached beside a screenshot, so `scripts/apple-geometry.sh`
/// and `scripts/keyboard-parity.sh` can read Apple's keyboard and Blurt's the
/// same way and put the two side by side.
@MainActor
enum KeyboardMeasure {
  /// Launches the app on `-BlurtProbeField <face>` and returns it with the
  /// field up and the keyboard asked for.
  static func launch(face: String, arguments: [String] = []) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments = ["-BlurtProbeField", face] + arguments
    app.launch()
    return app
  }

  /// Explicitly request letters for tests that compare alphabetic keyboards.
  static func showLetters(_ app: XCUIApplication) {
    let letters = app.keys.matching(NSPredicate(format: "label CONTAINS[c] %@ OR label == %@", "alphabetic", "ABC"))
      .firstMatch
    if letters.waitForExistence(timeout: 2) { letters.tap() }
  }

  /// Cycles the globe until Blurt's keyboard is up. Enable Blurt on
  /// the simulator once by hand (Settings → General → Keyboard → Keyboards).
  static func bringUpBlurt(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
    bringUp(
      app,
      until: blurtMark(app),
      named: "Blurt's keyboard (enable it in Settings → General → Keyboard)",
      file: file,
      line: line
    )
  }

  /// The iPad can cycle through Emoji first. Both Apple layouts expose a
  /// Keyboard element, so require a letter inside it before measuring.
  static func bringUpSystem(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
    let letter = app.keyboards.firstMatch.keys.matching(NSPredicate(format: "label ==[c] %@", "q")).firstMatch
    bringUp(
      app,
      until: letter,
      named: "the system keyboard (turn off 'simulate hardware keyboard' in Device Hub / Simulator)",
      file: file,
      line: line
    )
  }

  /// Waits for the on-screen keyboard to be up and still. To iOS 27 `typeText`
  /// is a hardware keyboard: it hides the one on screen, which slides back about
  /// a second later. A tap sent meanwhile goes to where a key isn't yet, or is
  /// lost. Call this between typing and the next tap.
  static func waitUntilSettled(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
    let key = app.keys.firstMatch
    let deadline = Date().addingTimeInterval(10)
    var last = CGRect.null
    var since = Date()
    while Date() < deadline {
      let frame = key.exists ? key.frame : .null
      if frame != last || frame.isNull || frame.minY < app.frame.midY || frame.maxY > app.frame.maxY {
        last = frame
        since = Date()
      } else if Date().timeIntervalSince(since) >= 1 {
        return
      }
      Thread.sleep(forTimeInterval: 0.1)
    }
    XCTFail("the keyboard never settled (last frame \(last))", file: file, line: line)
  }

  /// The mic stays put while the toolbar changes for setup, spelling and recording.
  static func blurtMark(_ app: XCUIApplication) -> XCUIElement {
    app.buttons.matching(NSPredicate(format: "identifier == %@", "blurt-mic")).firstMatch
  }

  /// Screen-space center coordinate for custom touch controls (`MicKey`, `GlyphKey`).
  static func centerCoordinate(of element: XCUIElement, in app: XCUIApplication) -> XCUICoordinate {
    let origin = element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    return app.coordinate(withNormalizedOffset: .zero).withOffset(
      CGVector(dx: origin.screenPoint.x - app.frame.minX, dy: origin.screenPoint.y - app.frame.minY)
    )
  }

  /// SwiftUI `Link` exposes as a button on iOS 18–26 and as a link on iOS 27+.
  static func menuLink(_ app: XCUIApplication, named title: String) -> XCUIElement {
    app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@", "blurt-menu-\(title)")).firstMatch
  }

  /// Waits for any keyboard, then hops with the globe until `target` is on
  /// screen. XCUITest sees the system keyboard as a keyboard and a custom one
  /// only through its controls, so the wait is for either.
  private static func bringUp(
    _ app: XCUIApplication, until target: XCUIElement, named what: String, file: StaticString, line: UInt
  ) {
    let blurt = blurtMark(app)
    let system = app.keyboards.firstMatch
    let deadline = Date().addingTimeInterval(15)
    while !blurt.exists, !system.exists, Date() < deadline { Thread.sleep(forTimeInterval: 0.5) }
    XCTAssertTrue(blurt.exists || system.exists, "no on-screen keyboard", file: file, line: line)
    var hops = 0
    while !target.waitForExistence(timeout: 2), hops < 6 {
      let continueTip = app.buttons["Continue"].firstMatch
      if continueTip.exists {
        continueTip.tap()
        continue
      }
      let globeButton = app.buttons["Next keyboard"].firstMatch
      let globeKey = app.keys["Next keyboard"].firstMatch
      let globe = globeButton.exists ? globeButton : globeKey
      XCTAssertTrue(
        globe.waitForExistence(timeout: 5), "no globe key: is more than one keyboard enabled?", file: file, line: line
      )
      globe.tap()
      hops += 1
    }
    XCTAssertTrue(target.exists, "\(what) never came up", file: file, line: line)
  }

  /// The record for one face: every key by name, the window, the keyboard's
  /// own frame (`keyboard`, or the union of the keys for a custom keyboard,
  /// which XCUITest shows only through its controls) and the other elements
  /// in it. `keys` are the elements that are keys; `others` whatever else
  /// the caller hands in, and `buttons` the keyboard's buttons, named with a
  /// `button:` prefix (Apple's shift, return and emoji keys are buttons to
  /// XCUITest, and apple-geometry.sh reads them under that name).
  static func record(
    face: String,
    app: XCUIApplication,
    keyboard: CGRect,
    keys: [XCUIElement],
    others: [XCUIElement],
    buttons: [XCUIElement] = []
  ) -> [String: Any] {
    var named: [String: Any] = [:]
    for key in keys {
      let name = key.identifier.isEmpty ? key.label : key.identifier
      guard !name.isEmpty, named[name] == nil else { continue }
      named[name] = rect(key.frame)
    }
    var rest: [String: Any] = [:]
    for element in others {
      let name = element.identifier.isEmpty ? element.label : element.identifier
      guard !name.isEmpty, rest[name] == nil else { continue }
      rest[name] = rect(element.frame)
    }
    for element in buttons {
      let name = "button:" + (element.identifier.isEmpty ? element.label : element.identifier)
      guard rest[name] == nil else { continue }
      rest[name] = rect(element.frame)
    }
    return [
      "face": face, "window": rect(app.windows.firstMatch.frame), "keyboard": rect(keyboard), "keys": named,
      "others": rest,
    ]
  }

  /// Attaches the record as `<prefix>-geometry-<face>.json` and the screen
  /// as `<prefix>-keyboard-<face>.png`, kept always.
  static func attach(_ record: [String: Any], prefix: String, face: String, app: XCUIApplication, to test: XCTestCase)
    throws
  {
    let data = try JSONSerialization.data(withJSONObject: record, options: [.prettyPrinted, .sortedKeys])
    let text = try XCTUnwrap(String(bytes: data, encoding: .utf8))
    let json = XCTAttachment(string: text)
    json.name = "\(prefix)-geometry-\(face).json"
    json.lifetime = .keepAlways
    test.add(json)
    let shot = XCTAttachment(screenshot: app.screenshot())
    shot.name = "\(prefix)-keyboard-\(face).png"
    shot.lifetime = .keepAlways
    test.add(shot)
  }

  static func rect(_ r: CGRect) -> [String: Double] {
    ["x": r.minX, "y": r.minY, "w": r.width, "h": r.height]
  }
}

extension KeyboardMeasure {
  static let typingFragments = [
    ("On my", " wa"), ("Good", " ni"), ("Thank", " yo"), ("See you", " tom"),
    ("I was", " wo"), ("I", " w"), ("", "hel"), ("", "tomor"), ("", "teh"),
    ("", "bec"), ("I’ll call you", " ba"), ("Talk to you", " la"),
    ("I ", "kn"), ("", "ot"), ("I ", "wa"), ("I ", "th"), ("", "ad"), ("", "fo"),
    ("", "tge"), ("", "thw"), ("", "woukd"), ("", "tommorow"),
    ("I ", "dont"), ("We ", "were"), ("", "im"), ("", "recieve"),
  ]
}

extension KeyboardMeasure {
  /// Return the marker as well, so a probe can verify the keyboard
  /// stayed active as the host moved between fields.
  static func selectKeyboard(in app: XCUIApplication, system: Bool) -> XCUIElement {
    if system {
      bringUpSystem(app)
      return app.keyboards.firstMatch
    }
    bringUpBlurt(app)
    return blurtMark(app)
  }

  /// Confirm each semantic tap reached the field. Under load the simulator can
  /// lose a key event. Retry only a missing letter, never a different input,
  /// Space, or a scored result. Make any such event visible in the run log.
  static func type(_ word: Substring, after prefix: String, in field: XCUIElement, app: XCUIApplication) {
    var text = prefix
    for letter in word {
      let key = app.keys[String(letter)].firstMatch
      let expected = text + String(letter)
      key.tap()
      if field.value as? String != expected {
        // A proxy edit can still be in flight after the remote key release.
        let received = NSPredicate(format: "value == %@", expected)
        let changed = XCTNSPredicateExpectation(predicate: received, object: field)
        if XCTWaiter.wait(for: [changed], timeout: 2) == .timedOut, field.value as? String == text {
          print("MISSED TAP|\(text)|\(letter)|")
          key.press(forDuration: 0.08)
          let delivered = XCTNSPredicateExpectation(predicate: received, object: field)
          XCTAssertEqual(XCTWaiter.wait(for: [delivered], timeout: 2), .completed)
        }
        XCTAssertEqual(field.value as? String, expected)
      }
      text = expected
    }
  }
}
