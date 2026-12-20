import XCTest

/// Always verify the input and keyboard. Dictionaries can learn words, so
/// report differences and scores without freezing a device's answers in CI.
@MainActor
final class KeyboardSpaceProbe: XCTestCase {
  // Feanor Labs' Auri iPhone Keyboard Benchmark 2026, CC BY 4.0. The original
  // corpus is a resource of this UI test target only.
  // https://github.com/Feanor-Labs/auri-keyboard-benchmark-2026/blob/27dd9106ae6837f60229b2b5f94cc81ae7f536ca/language-corpus.json
  // https://creativecommons.org/licenses/by/4.0/
  private struct Corpus: Decodable {
    struct Sample: Decodable {
      let id: String
      let expected: String
      let input: String?
      let context: String?
      let prefix: String?

      var text: String {
        [input, context, prefix].compactMap(\.self).joined(separator: " ")
      }
    }

    let correctionCases: [Sample]
    let completionCases: [Sample]
    let nextWordCases: [Sample]
  }

  private enum TaskKind {
    case correction, completion, nextWord
  }

  private struct Observation {
    let committed: String
    let choices: [String]
  }

  private func corpus() throws -> Corpus {
    let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "language-corpus", withExtension: "json"))
    let data = try JSONDecoder().decode(Corpus.self, from: Data(contentsOf: url))
    XCTAssertEqual([data.correctionCases.count, data.completionCases.count, data.nextWordCases.count], [50, 20, 20])
    return data
  }

  func testEverydayTyping() throws {
    try compare([
      "See you tomorr", "helo", "I think its", "My dog lost its", "I think ill", "I feel ill",
      "I will let you kno", "Thank you so mu", "Have a good nig", "I am goin", "I will be ther",
      "I love yuo", "wiht", "thabks", "gello", "woudl", "i", "cant", "I know were", "We sent teh",
    ])
  }

  func testShortFragments() throws {
    let spelling = Set(try corpus().correctionCases.map(\.text))
    try compare(KeyboardMeasure.typingFragments.map { $0 + $1 }.filter { !spelling.contains($0) })
  }

  func testTypos() throws {
    try compare(corpus().correctionCases.filter { $0.input != $0.expected }.map(\.text))
  }

  func testCorrectWords() throws {
    try compare(corpus().correctionCases.filter { $0.input == $0.expected }.map(\.text))
  }

  func testCompletions() throws {
    try compare(corpus().completionCases.map(\.text))
  }

  func testLanguageBenchmark() throws {
    continueAfterFailure = false
    let cases = try corpus()
    let corrections = try score(cases.correctionCases, task: .correction)
    let completions = try score(cases.completionCases, task: .completion)
    let predictions = try score(cases.nextWordCases, task: .nextWord)
    let total = 40 * Double(corrections) / 50 + Double(completions) + 15 * Double(predictions) / 20
    print("LANGUAGE|\(corrections)/50|\(completions)/20|\(predictions)/20|\(total)/75|")
  }

  private func score(_ samples: [Corpus.Sample], task: TaskKind) throws -> Int {
    let results = try capture(samples.map(\.text), system: false, task: task)
    var hits = 0
    for sample in samples {
      let result = try XCTUnwrap(results[sample.text])
      if task == .nextWord { XCTAssertEqual(result.committed, sample.text + " ") }
      let correct =
        task == .correction
        ? result.committed == sample.expected + " " : result.choices.prefix(3).contains(sample.expected)
      if correct { hits += 1 }
      let choices = result.choices.joined(separator: ",")
      print("CASE|\(sample.id)|\(sample.text)|\(sample.expected)|\(result.committed)|\(choices)|\(correct)|")
    }
    return hits
  }

  private func compare(_ samples: [String]) throws {
    continueAfterFailure = false
    let apple = try capture(samples, system: true)
    let blurt = try capture(samples, system: false)
    var matches = 0
    for sample in samples {
      let reference = try XCTUnwrap(apple[sample]).committed
      let actual = try XCTUnwrap(blurt[sample]).committed
      if actual == reference { matches += 1 }
      print("SPACE|\(sample)|\(reference)|\(actual)|")
    }
    print("SPACE matches: \(matches)/\(samples.count)")
  }

  private func capture(
    _ samples: [String], system: Bool, task: TaskKind = .correction
  ) throws -> [String: Observation] {
    // Only prefill context. Pasting the last word bypasses the keyboard's spelling service.
    let words = samples.map { $0.split(separator: " ").last ?? "" }
    let prefixes = zip(samples, words).map { $0.dropLast($1.count) }
    let app = KeyboardMeasure.launch(
      face: "light", arguments: ["-BlurtProbePrefixes", prefixes.joined(separator: "|")]
    )
    defer { app.terminate() }
    if system {
      KeyboardMeasure.bringUpSystem(app)
    } else {
      KeyboardMeasure.bringUpBlurt(app)
    }
    let marker = system ? app.keyboards.firstMatch : KeyboardMeasure.blurtMark(app)
    let field = app.textFields["probe-field"].firstMatch
    var results: [String: Observation] = [:]
    for (index, sample) in samples.enumerated() {
      if index > 0 { app.buttons["probe-next"].firstMatch.tap() }
      type(words[index], after: prefixes[index], in: field, app: app)
      // The keyboard runs out of process. Give its last key release time to
      // reach the host before checking the field or sampling the toolbar.
      Thread.sleep(forTimeInterval: 0.35)
      XCTAssertEqual(field.value as? String, sample)
      XCTAssertTrue(marker.exists)
      if task == .nextWord {
        app.keys["space"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 0.35)
      }
      let shot = XCTAttachment(screenshot: app.screenshot())
      shot.name = "\(system ? "apple" : "blurt")-\(sample).png"
      shot.lifetime = .keepAlways
      add(shot)
      let choices = task == .correction ? [] : suggestions(app)
      if task != .nextWord { app.keys["space"].firstMatch.tap() }
      let text = try XCTUnwrap(field.value as? String)
      XCTAssertTrue(text.hasSuffix(" "), "Space missing after \(sample.debugDescription)")
      results[sample] = Observation(committed: text, choices: choices)
    }
    return results
  }

  /// Confirm each semantic tap reached the field. Under load the simulator can
  /// lose a key event. Retry only a missing letter, never a different input,
  /// Space, or a scored result. Make any such event visible in the run log.
  private func type(_ word: Substring, after prefix: Substring, in field: XCUIElement, app: XCUIApplication) {
    var text = String(prefix)
    for letter in word {
      let key = app.keys[String(letter)].firstMatch
      let expected = text + String(letter)
      key.tap()
      if field.value as? String != expected {
        // A proxy edit can still be in flight after the remote key release.
        Thread.sleep(forTimeInterval: 0.6)
        if field.value as? String == text {
          print("MISSED TAP|\(text)|\(letter)|")
          key.tap()
        }
        XCTAssertEqual(field.value as? String, expected)
      }
      text = expected
    }
  }

  private func suggestions(_ app: XCUIApplication) -> [String] {
    let labels = NSPredicate(format: "label BEGINSWITH 'Use ' OR label BEGINSWITH 'Keep '")
    let buttons = app.buttons.matching(labels).allElementsBoundByAccessibilityElement
    XCTAssertLessThanOrEqual(buttons.count, 3)
    let visible = buttons.filter(\.isHittable)
    XCTAssertFalse(visible.isEmpty, "No suggestions on the keyboard")
    return visible.map { String($0.label.drop { $0 != " " }.dropFirst()) }
  }
}
