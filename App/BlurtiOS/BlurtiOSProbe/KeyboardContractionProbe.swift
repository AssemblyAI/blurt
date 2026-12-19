import XCTest

/// Run separately from the normal flows. Compare actual English key taps in
/// fresh fields so the preceding case cannot become autocorrection context.
@MainActor
final class KeyboardContractionProbe: XCTestCase {
  private let samples = [
    "im", "dont", "cant", "youre", "ive", "isnt", "didnt", "doesnt", "wont", "couldnt", "wouldnt",
    "shouldnt", "havent", "theyre", "thats", "whats", "well", "were", "its", "ill",
    "We were", "It works well", "I feel ill", "The dog wagged its", "Today im", "I cant",
    "I dont.", "You cant.",
  ]

  func testCompare() throws {
    let apple = try samples.map { try type($0, system: true) }
    let blurt = try samples.map { try type($0, system: false) }
    for (index, sample) in samples.enumerated() {
      XCTAssertEqual(blurt[index], apple[index], "Typing \(sample.debugDescription)")
    }
  }

  func testNamePossessive() throws {
    for sentences in [false, true] {
      let phrase = "florences stomach"
      let apple = try typeKeys(phrase, after: "", system: true, sentences: sentences)
      let blurt = try typeKeys(phrase, after: "", system: false, sentences: sentences)
      XCTAssertEqual(blurt, apple)
    }
  }

  private func type(_ sample: String, system: Bool) throws -> String {
    let suffix = try XCTUnwrap(sample.split(separator: " ").last)
    let prefix = String(sample.dropLast(suffix.count))
    return try typeKeys(String(suffix), after: prefix, system: system, sentences: false)
  }

  private func typeKeys(_ keys: String, after prefix: String, system: Bool, sentences: Bool) throws -> String {
    var arguments = ["-BlurtProbeText", prefix]
    if sentences { arguments.append("-BlurtProbeSentences") }
    let app = KeyboardMeasure.launch(face: "light", arguments: arguments)
    defer { app.terminate() }
    if system {
      KeyboardMeasure.bringUpSystem(app)
    } else {
      KeyboardMeasure.bringUpBlurt(app)
    }
    for letter in keys where letter != "." {
      if letter == " " {
        app.keys["space"].firstMatch.tap()
      } else {
        app.keys.matching(NSPredicate(format: "label ==[c] %@", String(letter))).firstMatch.tap()
      }
    }
    if keys.last == "." {
      if system {
        app.keys["more"].firstMatch.tap()
        app.keys["."].firstMatch.tap()
      } else {
        app.keys.matching(NSPredicate(format: "label CONTAINS[c] 'numeric' OR label == '123'")).firstMatch.tap()
        app.keys.matching(NSPredicate(format: "label IN {'.', 'period', 'full stop'}")).firstMatch.tap()
      }
    } else {
      app.keys["space"].firstMatch.tap()
    }
    let value = try XCTUnwrap(app.textFields.firstMatch.value as? String)
    print("CONTRACTION|\(system ? "Apple" : "Blurt")|\(prefix + keys)|\(value)|")
    return value
  }
}
