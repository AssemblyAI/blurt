import XCTest

/// Tap every word, carrying forward exactly what each keyboard committed.
/// The runner scores complete fields against phrases.json, including clean controls.
@MainActor
final class KeyboardPhraseProbe: XCTestCase {
  private struct Sample: Decodable {
    let keys: String
  }

  func testApple() throws { try capture(system: true) }
  func testBlurt() throws { try capture(system: false) }

  private func capture(system: Bool) throws {
    continueAfterFailure = false
    let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "phrases", withExtension: "json"))
    let corpus = try JSONDecoder().decode([String: [Sample]].self, from: Data(contentsOf: url))
    let split = ProcessInfo.processInfo.environment["BLURT_PHRASES"] ?? "dev"
    // A probe interrupted by a lost input can start at the first unscored
    // phrase. The scorer still requires exactly one row for every input.
    let offset = Int(ProcessInfo.processInfo.environment["BLURT_PHRASE_OFFSET"] ?? "0")
    let start = try XCTUnwrap(offset)
    let rows = try XCTUnwrap(corpus[split])
    XCTAssertTrue(rows.indices.contains(start))
    let samples = rows.dropFirst(start)
    let app = KeyboardMeasure.launch(
      face: "light",
      arguments: ["-BlurtProbeTiming", "-BlurtProbePrefixes", String(repeating: "|", count: samples.count - 1)]
    )
    defer { app.terminate() }
    let marker = KeyboardMeasure.selectKeyboard(in: app, system: system)
    let field = app.textFields["probe-field"].firstMatch
    let name = system ? "Apple" : "Blurt"
    for (index, sample) in samples.enumerated() {
      if index > 0 { app.buttons["probe-next"].firstMatch.tap() }
      XCTAssertTrue(marker.exists || marker.waitForExistence(timeout: 3))
      var trace: [String] = []
      var timings: [String] = []
      for word in sample.keys.split(separator: " ") {
        KeyboardMeasure.type(word, after: trace.last ?? "", in: field, app: app)
        timings.append(try commit(in: field, app: app))
        trace.append(try XCTUnwrap(field.value as? String))
      }
      XCTAssertTrue(marker.exists)
      let id = "\(split)|\(name)|\(sample.keys)"
      print("PHRASE|\(id)|\(trace.joined(separator: "|"))|")
      print("SPACE_NS|\(id)|\(timings.joined(separator: "|"))|")
    }
  }

  private func commit(in field: XCUIElement, app: XCUIApplication) throws -> String {
    // Resolve the key before starting the clock. Both keyboards get the same
    // app-relative tap, independent of how deep the key is in the UI tree.
    let rect = app.keys["space"].firstMatch.frame
    let tap = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: rect.midX, dy: rect.midY))
    let start = DispatchTime.now().uptimeNanoseconds
    tap.tap()
    // Include any delayed correction, without billing this wait to either keyboard.
    Thread.sleep(forTimeInterval: 0.35)
    if (field.value as? String)?.hasSuffix(" ") != true {
      let committed = NSPredicate(format: "value ENDSWITH ' '")
      let space = XCTNSPredicateExpectation(predicate: committed, object: field)
      XCTAssertEqual(XCTWaiter.wait(for: [space], timeout: 3), .completed, "Missing Space in \(field)")
    }
    let end = try XCTUnwrap(UInt64(field.label))
    XCTAssertGreaterThan(end, start)
    return String(end - start)
  }
}
