import XCTest

/// Reads Blurt's keyboard the way `AppleKeyboardProbe` reads Apple's — the
/// extension in its own process over the same field, on both faces — so
/// `scripts/keyboard-parity.sh` can put every key of the two side by side.
/// XCUITest has no keyboard element for a custom keyboard, only its
/// controls: the keys are the keys and buttons in the bottom of the window,
/// and the keyboard's frame is their union plus the bar's.
final class BlurtKeyboardProbe: XCTestCase {
  @MainActor
  func testMeasure() throws {
    for face in ["light", "dark"] {
      let app = KeyboardMeasure.launch(face: face)
      KeyboardMeasure.bringUpBlurt(app)
      KeyboardMeasure.showLetters(app)
      Thread.sleep(forTimeInterval: 2)
      // Keys and buttons only: anything wider (otherElements, the tree) is a
      // snapshot of the whole extension that times out.
      let keys = KeyboardMeasure.blurtKeyboardElements(in: app, includeButtons: true)
      let union = keys.map(\.frame).reduce(CGRect.null) { $0.union($1) }
      let record = KeyboardMeasure.record(face: face, app: app, keyboard: union, keys: keys, others: [])
      try KeyboardMeasure.attach(record, prefix: "blurt", face: face, app: app, to: self)
      app.terminate()
    }
  }
}
