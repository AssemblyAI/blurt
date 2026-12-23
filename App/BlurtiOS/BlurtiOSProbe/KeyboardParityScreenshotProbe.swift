import XCTest

/// Side-by-side screenshot and geometry parity proof against Apple's real system keyboard
/// across light and dark appearances, orientations (portrait & landscape on iPad),
/// and every keyboard page (alphabetic, shifted, numeric, symbolic).
@MainActor
final class KeyboardParityScreenshotProbe: XCTestCase {
  private static let tolerance: CGFloat = 0.5

  func testAutomaticReturnKey() {
    continueAfterFailure = false
    let app = KeyboardMeasure.launch(face: "light", arguments: ["-BlurtProbeTraits"])
    defer { app.terminate() }
    let search = app.textFields["Search"]
    let message = app.textFields["Message"]
    KeyboardMeasure.bringUpSystem(app)
    message.tap()
    attachScreenshot(app, name: "apple-empty-send.png")
    search.tap()
    attachScreenshot(app, name: "apple-empty-search.png")
    app.keys["a"].firstMatch.tap()
    attachScreenshot(app, name: "apple-filled-search.png")
    app.keys["delete"].firstMatch.tap()
    KeyboardMeasure.bringUpBlurt(app)

    // iOS 26 reports Go for a web search field.
    let key = app.keys.matching(NSPredicate(format: "label IN %@", ["Search", "Go"])).firstMatch
    XCTAssertTrue(key.waitForExistence(timeout: 3))
    attachScreenshot(app, name: "blurt-empty-search.png")
    XCTAssertFalse(key.isEnabled)
    key.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    XCTAssertNotEqual(search.label, "Submitted")
    app.keys["a"].firstMatch.tap()
    XCTAssertTrue(key.wait(for: \.isEnabled, toEqual: true, timeout: 2))
    attachScreenshot(app, name: "blurt-filled-search.png")
    app.keys["Delete"].firstMatch.tap()
    XCTAssertTrue(key.wait(for: \.isEnabled, toEqual: false, timeout: 2))

    app.textFields["URL"].tap()
    XCTAssertTrue(app.keys["Go"].firstMatch.isEnabled)
    message.tap()
    let send = app.keys["Send"].firstMatch
    XCTAssertTrue(send.waitForExistence(timeout: 3))
    XCTAssertFalse(send.isEnabled)
    attachScreenshot(app, name: "blurt-empty-send.png")
    app.keys["H"].firstMatch.tap()
    XCTAssertTrue(send.isEnabled)
    send.tap()
    XCTAssertEqual(message.label, "Submitted")
  }

  func testAppearanceAfterSwitchingBack() throws {
    let dark = XCUIDevice.shared.appearance == .dark
    let app = KeyboardMeasure.launch(face: dark ? "light" : "dark", arguments: ["-BlurtProbeTraits"])
    defer { app.terminate() }
    KeyboardMeasure.bringUpBlurt(app)
    try checkSpacebar(app, dark: !dark, name: "explicit")

    let message = app.textFields["Message"]
    message.tap()
    try checkSpacebar(app, dark: dark, name: "default")

    app.textFields["probe-field"].tap()
    app.buttons["probe-dismiss"].tap()
    message.tap()
    try checkSpacebar(app, dark: dark, name: "reopened")

    app.textFields["probe-field"].tap()
    KeyboardMeasure.bringUpSystem(app)
    message.tap()
    KeyboardMeasure.bringUpBlurt(app)
    try checkSpacebar(app, dark: dark, name: "switched-back")
  }

  /// The empty spacebar reflects the palette without any lettering or active Shift tint.
  private func checkSpacebar(_ app: XCUIApplication, dark: Bool, name: String) throws {
    let space = app.keys["space"].firstMatch
    XCTAssertTrue(space.waitForExistence(timeout: 3))
    attachScreenshot(app, name: "appearance-\(name).png")
    let image = try XCTUnwrap(space.screenshot().image.cgImage)
    XCTAssertEqual(try isDark(image), dark, "\(name) spacebar")
    if #available(iOS 26, *), UIDevice.current.userInterfaceIdiom == .phone {
      // The probe's background stays opposite the system scheme in every field.
      let screen = try XCTUnwrap(app.screenshot().image.cgImage)
      let corner = CGRect(x: 0, y: screen.height - 8, width: 8, height: 8)
      let outside = try XCTUnwrap(screen.cropping(to: corner))
      XCTAssertEqual(try isDark(outside), XCUIDevice.shared.appearance != .dark, "\(name) rounded corner")
    }
  }

  private func isDark(_ image: CGImage) throws -> Bool {
    let context = try unsafe XCTUnwrap(
      CGContext(
        data: nil,
        width: 1,
        height: 1,
        bitsPerComponent: 8,
        bytesPerRow: 1,
        space: CGColorSpaceCreateDeviceGray(),
        bitmapInfo: CGImageAlphaInfo.none.rawValue
      )
    )
    context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    return try unsafe XCTUnwrap(context.data).load(as: UInt8.self) < 170
  }

  func testParityScreenshots() {
    let orientations: [(String, UIDeviceOrientation)] =
      UIDevice.current.userInterfaceIdiom == .pad
      ? [("portrait", .portrait), ("landscape", .landscapeLeft)]
      : [("portrait", .portrait)]
    defer { XCUIDevice.shared.orientation = .portrait }

    for (orientationName, orientation) in orientations {
      XCUIDevice.shared.orientation = orientation
      for face in ["light", "dark"] {
        let tag = "\(orientationName)-\(face)"
        let appleKeys = captureApple(face: face, tag: tag)
        let blurtKeys = captureBlurt(face: face, tag: tag)
        assertGeometricParity(apple: appleKeys, blurt: blurtKeys, tag: tag)
      }
    }
  }

  private func captureApple(face: String, tag: String) -> [String: CGRect] {
    let app = KeyboardMeasure.launch(face: face)
    defer { app.terminate() }
    KeyboardMeasure.bringUpSystem(app)
    let keyboard = app.keyboards.firstMatch
    Thread.sleep(forTimeInterval: 1.5)  // wait-ok: let system keyboard animation settle before screenshot
    attachScreenshot(app, name: "parity-apple-\(tag)-alpha.png")
    var frames: [String: CGRect] = [:]
    for key in keyboard.keys.allElementsBoundByIndex {
      let name = key.identifier.isEmpty ? key.label : key.identifier
      if !name.isEmpty, frames[name] == nil { frames[name] = key.frame }
    }
    for button in keyboard.buttons.allElementsBoundByIndex.prefix(24) {
      let name = button.identifier.isEmpty ? button.label : button.identifier
      if !name.isEmpty, frames[name] == nil { frames[name] = button.frame }
    }
    if UIDevice.current.userInterfaceIdiom == .phone {
      captureApplePages(app, tag: tag)
    }
    return frames
  }

  private func captureApplePages(_ app: XCUIApplication, tag: String) {
    let keyboard = app.keyboards.firstMatch
    let shift = keyboard.buttons["shift"].firstMatch
    let position = shift.frame
    shift.tap()
    attachScreenshot(app, name: "parity-apple-\(tag)-upper.png")
    keyboard.keys["more"].firstMatch.tap()
    attachScreenshot(app, name: "parity-apple-\(tag)-numeric.png")
    // Apple's symbol switch occupies the same position as Shift.
    let origin = app.coordinate(withNormalizedOffset: .zero)
    origin.withOffset(CGVector(dx: position.midX, dy: position.midY)).tap()
    attachScreenshot(app, name: "parity-apple-\(tag)-symbolic.png")
  }

  private func captureBlurt(face: String, tag: String) -> [String: CGRect] {
    let app = KeyboardMeasure.launch(face: face)
    defer { app.terminate() }
    KeyboardMeasure.bringUpBlurt(app)
    KeyboardMeasure.showLetters(app)
    Thread.sleep(forTimeInterval: 1.5)  // wait-ok: let Blurt keyboard layout settle before screenshot
    attachScreenshot(app, name: "parity-blurt-\(tag)-alpha.png")

    let window = app.windows.firstMatch.frame
    let hostBar = ["Next keyboard", "dictation", "Dictate"]
    let elements = app.keys.allElementsBoundByAccessibilityElement.filter { element in
      let frame = element.frame
      let name = element.identifier.isEmpty ? element.label : element.identifier
      return frame.minY > window.midY && frame.width > 0 && !hostBar.contains(name)
    }
    var frames: [String: CGRect] = [:]
    for key in elements {
      let name = key.identifier.isEmpty ? key.label : key.identifier
      if !name.isEmpty, frames[name] == nil { frames[name] = key.frame }
    }

    captureSecondaryPages(app: app, tag: tag)
    return frames
  }

  private func captureSecondaryPages(app: XCUIApplication, tag: String) {
    let shift = app.keys.matching(NSPredicate(format: "label ==[c] %@", "shift")).firstMatch
    if shift.exists {
      shift.tap()
      Thread.sleep(forTimeInterval: 0.4)  // wait-ok: let uppercase key caps render
      attachScreenshot(app, name: "parity-blurt-\(tag)-upper.png")
      shift.tap()
    }
    let numbers = app.keys.matching(NSPredicate(format: "label == %@", "123")).firstMatch
    if numbers.exists {
      numbers.tap()
      Thread.sleep(forTimeInterval: 0.4)  // wait-ok: let numeric page render
      attachScreenshot(app, name: "parity-blurt-\(tag)-numeric.png")
      let symbols = app.keys.matching(NSPredicate(format: "label ==[c] %@", "symbols")).firstMatch
      if symbols.exists {
        symbols.tap()
        Thread.sleep(forTimeInterval: 0.4)  // wait-ok: let symbolic page render
        attachScreenshot(app, name: "parity-blurt-\(tag)-symbolic.png")
      }
      let abc = app.keys.matching(NSPredicate(format: "label == %@", "ABC")).firstMatch
      if abc.exists { abc.tap() }
    }
    let emoji = app.keys["emoji"].firstMatch
    if emoji.waitForExistence(timeout: 2) {
      emoji.tap()
      let closeEmoji = app.buttons["ABC"].firstMatch
      XCTAssertTrue(closeEmoji.waitForExistence(timeout: 2), "[\(tag)] emoji palette did not open")
      attachScreenshot(app, name: "parity-blurt-\(tag)-emoji.png")
      closeEmoji.tap()
    }
  }

  private func assertGeometricParity(apple: [String: CGRect], blurt: [String: CGRect], tag: String) {
    for letter in "qwertyuiopasdfghjklzxcvbnm" {
      let name = String(letter)
      guard let appleFrame = apple[name], let blurtFrame = blurt[name] ?? blurt[name.uppercased()] else {
        XCTFail("[\(tag)] missing letter key \(name)")
        continue
      }
      if UIDevice.current.userInterfaceIdiom == .phone {
        XCTAssertEqual(
          blurtFrame.width,
          appleFrame.width,
          accuracy: Self.tolerance,
          "[\(tag)] key \(name) width mismatch"
        )
        XCTAssertEqual(
          blurtFrame.height,
          appleFrame.height,
          accuracy: Self.tolerance,
          "[\(tag)] key \(name) height mismatch"
        )
      }
    }
    XCTAssertNotNil(blurt["space"], "[\(tag)] missing space key")
    XCTAssertNotNil(blurt["Delete"], "[\(tag)] missing Delete key")
    XCTAssertNotNil(blurt["Shift"], "[\(tag)] missing Shift key")
    XCTAssertNotNil(blurt["123"], "[\(tag)] missing 123 key")
    if UIDevice.current.userInterfaceIdiom == .pad {
      XCTAssertNotNil(blurt["Tab"], "[\(tag)] missing iPad Tab key")
      XCTAssertNotNil(blurt["Caps Lock"], "[\(tag)] missing iPad Caps Lock key")
      XCTAssertNotNil(blurt["Hide keyboard"], "[\(tag)] missing iPad Hide keyboard key")
    }
  }

  private func attachScreenshot(_ app: XCUIApplication, name: String) {
    let attachment = XCTAttachment(screenshot: app.screenshot())
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }
}
