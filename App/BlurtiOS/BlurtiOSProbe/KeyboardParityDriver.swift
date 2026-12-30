import XCTest

/// Coordinate-cached driver shared by `KeyboardTypingParityProbe` to run side-by-side
/// typing scenarios on both Apple's stock keyboard and Blurt's keyboard.
@MainActor
enum KeyboardParityDriver {
  enum Step {
    case type(String)
    case space
    case doubleSpace
    case returnKey
    case backspace
    case shift
    case doubleShift
    case numeric
    case letters
    case pause(TimeInterval)
    case tapMiddleSuggestion
    case tapLeftSuggestion
  }

  struct Scenario {
    let name: String
    let prefix: String
    let steps: [Step]
    let reportPage: Bool

    init(_ name: String, _ steps: [Step], prefix: String = "", reportPage: Bool = false) {
      self.name = name
      self.prefix = prefix
      self.steps = steps
      self.reportPage = reportPage
    }
  }

  struct KeyCache {
    var letters: [Character: CGPoint] = [:]
    var numericKeys: [Character: CGPoint] = [:]
    var space: CGPoint = .zero
    var backspace: CGPoint = .zero
    var shift: CGPoint = .zero
    var returnKey: CGPoint = .zero
    var numeric: CGPoint = .zero
    var abc: CGPoint = .zero
  }

  static func compareSpaceSamples(_ samples: [String]) {
    let scenarios = samples.map { sample -> Scenario in
      let lastWord = sample.split(separator: " ").last.map(String.init) ?? ""
      let prefix = String(sample.dropLast(lastWord.count))
      return Scenario(sample, [.type(lastWord), .space], prefix: prefix)
    }
    let apple = runScenarios(scenarios, system: true, sentences: false, multiline: false, includeNumeric: false)
    let blurt = runScenarios(scenarios, system: false, sentences: false, multiline: false, includeNumeric: false)
    KeyboardMeasure.reportComparison(
      prefix: "PARITY",
      names: samples,
      apple: apple,
      blurt: blurt,
      debugValue: false,
      includeDiffCount: true
    )
  }

  static func compareScenarios(_ scenarios: [Scenario], sentences: Bool, multiline: Bool) {
    let apple = runScenarios(scenarios, system: true, sentences: sentences, multiline: multiline)
    let blurt = runScenarios(scenarios, system: false, sentences: sentences, multiline: multiline)
    KeyboardMeasure.reportComparison(prefix: "SCENARIO", names: scenarios.map(\.name), apple: apple, blurt: blurt)
  }

  private static func runScenarios(
    _ scenarios: [Scenario], system: Bool, sentences: Bool, multiline: Bool, includeNumeric: Bool = true
  ) -> [String: String] {
    var args = ["-BlurtProbePrefixes", scenarios.map(\.prefix).joined(separator: "|")]
    if sentences { args.append("-BlurtProbeSentences") }
    if multiline { args.append("-BlurtProbeMultiline") }
    let app = KeyboardMeasure.launch(face: "light", arguments: args)
    defer { app.terminate() }
    let marker = KeyboardMeasure.selectKeyboard(in: app, system: system)
    let field = multiline ? app.textViews["probe-field"].firstMatch : app.textFields["probe-field"].firstMatch
    ensureLetters(in: app, system: system)
    let cache = buildKeyCache(in: app, system: system, includeNumeric: includeNumeric)
    let nextButton = app.buttons["probe-next"].firstMatch
    var results: [String: String] = [:]
    for (index, scenario) in scenarios.enumerated() {
      if index > 0 { nextButton.tap() }
      // A new field can still be sliding its keyboard into place. An immediate
      // double tap at the cached Space position can hit V on the way up.
      if case .doubleSpace = scenario.steps.first {
        KeyboardMeasure.waitUntilSettled(app)
        XCTAssertEqual(field.value as? String, scenario.prefix)
        XCTAssertTrue(app.keys["space"].firstMatch.frame.contains(cache.space))
      }
      if index == 0 {
        XCTAssertTrue(marker.exists || marker.waitForExistence(timeout: 3), "Lost keyboard on \(scenario.name)")
      }
      var onLetters = true
      for step in scenario.steps {
        perform(step, in: app, system: system, cache: cache, onLetters: &onLetters)
      }
      Thread.sleep(forTimeInterval: 0.15)
      var value = (field.value as? String) ?? ""
      if scenario.reportPage {
        let nowLetters = app.keys.matching(NSPredicate(format: "label ==[c] 'q'")).firstMatch.exists
        value += " [page=\(nowLetters ? "ABC" : "123")]"
      }
      results[scenario.name] = value
    }
    return results
  }
}

extension KeyboardParityDriver {
  private static func buildKeyCache(in app: XCUIApplication, system: Bool, includeNumeric: Bool = false) -> KeyCache {
    var cache = KeyCache()
    populateAlphabeticCache(&cache, in: app, system: system)
    XCTAssertNotEqual(cache.space, .zero, "space key not found for \(system ? "Apple" : "Blurt")")
    XCTAssertNotEqual(cache.numeric, .zero, "numeric key not found for \(system ? "Apple" : "Blurt")")
    XCTAssertEqual(cache.letters.count, 26, "letters missing for \(system ? "Apple" : "Blurt")")
    if includeNumeric {
      populateNumericCache(&cache, in: app, system: system)
    }
    return cache
  }

  private static func populateAlphabeticCache(_ cache: inout KeyCache, in app: XCUIApplication, system: Bool) {
    for el in app.keys.allElementsBoundByAccessibilityElement {
      let frame = el.frame
      guard frame.width > 0, frame.height > 0 else { continue }
      recordAlphabeticKey(
        el.label, id: el.identifier, point: CGPoint(x: frame.midX, y: frame.midY), system: system, into: &cache
      )
    }
    fillMissingControls(&cache, in: app, system: system)
  }

  private static func recordAlphabeticKey(
    _ label: String, id: String, point: CGPoint, system: Bool, into cache: inout KeyCache
  ) {
    let lower = label.lowercased()
    if label.count == 1, let ch = lower.first, ch.isASCII, ch.isLetter {
      cache.letters[ch] = point
    } else if lower == "space" || id == "space" {
      cache.space = point
    } else if lower == "delete" || lower == "backspace" {
      cache.backspace = point
    } else if lower == "shift" {
      cache.shift = point
    } else if lower == "return" || lower == "newline" || id == "return" {
      cache.returnKey = point
    } else if (system && (id == "more" || label == "numbers")) || (!system && label == "123") {
      cache.numeric = point
    }
  }

  private static func fillMissingControls(_ cache: inout KeyCache, in app: XCUIApplication, system: Bool) {
    if cache.space == .zero {
      let f = app.keys["space"].firstMatch.frame
      cache.space = CGPoint(x: f.midX, y: f.midY)
    }
    if cache.numeric == .zero {
      let key = app.numericKey(system: system)
      cache.numeric = CGPoint(x: key.frame.midX, y: key.frame.midY)
    }
    if cache.shift == .zero {
      let f = app.shiftKey(system: system).frame
      cache.shift = CGPoint(x: f.midX, y: f.midY)
    }
    if cache.returnKey == .zero {
      let btn = app.buttons["Return"].firstMatch
      if btn.exists { cache.returnKey = CGPoint(x: btn.frame.midX, y: btn.frame.midY) }
    }
  }

  private static func populateNumericCache(_ cache: inout KeyCache, in app: XCUIApplication, system: Bool) {
    app.tap(point: cache.numeric)
    Thread.sleep(forTimeInterval: 0.2)
    let aliasToChar: [String: Character] = [
      "hyphen": "-", "period": ".", "full stop": ".", "comma": ",",
      "question mark": "?", "exclamation mark": "!", "apostrophe": "'",
      "quotation mark": "\"", "colon": ":", "semicolon": ";", "slash": "/",
      "left parenthesis": "(", "right parenthesis": ")",
    ]
    for el in app.keys.allElementsBoundByAccessibilityElement {
      let frame = el.frame
      guard frame.width > 0, frame.height > 0 else { continue }
      let pt = CGPoint(x: frame.midX, y: frame.midY)
      if el.label.count == 1, let ch = el.label.first {
        cache.numericKeys[ch] = pt
      } else if let ch = aliasToChar[el.label.lowercased()] {
        cache.numericKeys[ch] = pt
      } else if (system && (el.identifier == "more" || el.label == "letters")) || (!system && el.label == "ABC") {
        cache.abc = pt
      }
    }
    if cache.abc == .zero { cache.abc = cache.numeric }
    app.tap(point: cache.abc)
    Thread.sleep(forTimeInterval: 0.2)
  }

  private static func perform(
    _ step: Step, in app: XCUIApplication, system: Bool, cache: KeyCache, onLetters: inout Bool
  ) {
    switch step {
    case .type(let string):
      for ch in string {
        typeCharacter(ch, in: app, system: system, cache: cache, onLetters: &onLetters)
      }

    case .space, .doubleSpace, .returnKey:
      performCommit(step, in: app, cache: cache)
      onLetters = true

    case .backspace, .shift, .doubleShift:
      performModifier(step, in: app, cache: cache)

    case .numeric, .letters:
      switchPage(step, in: app, cache: cache, onLetters: &onLetters)

    case .pause(let seconds):
      Thread.sleep(forTimeInterval: seconds)

    case .tapMiddleSuggestion:
      Thread.sleep(forTimeInterval: 0.3)
      tapMiddleSuggestion(in: app, system: system)

    case .tapLeftSuggestion:
      Thread.sleep(forTimeInterval: 0.3)
      tapLeftSuggestion(in: app, system: system)
    }
  }

  private static func performCommit(_ step: Step, in app: XCUIApplication, cache: KeyCache) {
    switch step {
    case .space:
      app.tap(point: cache.space)

    case .doubleSpace:
      app.doubleTap(point: cache.space)

    case .returnKey:
      app.tap(point: cache.returnKey)

    default:
      break
    }
  }

  private static func performModifier(_ step: Step, in app: XCUIApplication, cache: KeyCache) {
    switch step {
    case .backspace:
      app.tap(point: cache.backspace)

    case .shift:
      app.tap(point: cache.shift)

    case .doubleShift:
      app.doubleTap(point: cache.shift)

    default:
      break
    }
  }

  private static func switchPage(_ step: Step, in app: XCUIApplication, cache: KeyCache, onLetters: inout Bool) {
    if case .numeric = step, onLetters {
      app.tap(point: cache.numeric)
      onLetters = false
    } else if case .letters = step, !onLetters {
      app.tap(point: cache.abc)
      onLetters = true
    }
  }

  private static func typeCharacter(
    _ ch: Character, in app: XCUIApplication, system: Bool, cache: KeyCache, onLetters: inout Bool
  ) {
    if ch == " " {
      app.tap(point: cache.space)
      onLetters = true
      return
    }
    if ch.isLetter, let lower = ch.lowercased().first, let pt = cache.letters[lower] {
      if !onLetters {
        app.tap(point: cache.abc)
        onLetters = true
      }
      app.tap(point: pt)
      return
    }
    if let pt = cache.numericKeys[ch] {
      if onLetters {
        app.tap(point: cache.numeric)
        onLetters = false
      }
      app.tap(point: pt)
      if ch == "'" {
        onLetters = app.isOnLetters
      }
      return
    }
    if onLetters {
      app.tap(point: cache.numeric)
      onLetters = false
    }
    if !tapSymbolKey(String(ch), in: app) {
      tapSymbols(in: app, system: system)
      _ = tapSymbolKey(String(ch), in: app)
    }
  }

  @discardableResult
  private static func tapSymbolKey(_ s: String, in app: XCUIApplication) -> Bool {
    let key = app.keys[s].firstMatch
    if key.exists, key.isHittable {
      key.tap()
      return true
    }
    return false
  }

  static func ensureLetters(in app: XCUIApplication, system: Bool) {
    guard !app.isOnLetters else {
      return
    }
    let key = system ? app.keys["more"].firstMatch : app.keys["ABC"].firstMatch
    if key.exists { key.tap() }
  }

  private static func tapSymbols(in app: XCUIApplication, system: Bool) {
    let pred =
      system
      ? NSPredicate(format: "label == 'symbols' OR label == '#+='")
      : NSPredicate(format: "label == 'symbols'")
    let key = app.keys.matching(pred).firstMatch
    if key.exists { key.tap() }
  }

  private static func tapMiddleSuggestion(in app: XCUIApplication, system: Bool) {
    if system {
      let q = app.letterKey("q")
      app.tap(point: CGPoint(x: app.frame.midX, y: q.frame.minY - 22))
    } else {
      let btns = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Use '"))
        .allElementsBoundByAccessibilityElement.filter(\.isHittable)
      btns.first?.tap()
    }
  }

  private static func tapLeftSuggestion(in app: XCUIApplication, system: Bool) {
    if system {
      let q = app.letterKey("q")
      app.tap(point: CGPoint(x: app.frame.width / 6, y: q.frame.minY - 22))
    } else {
      let pred = NSPredicate(format: "label BEGINSWITH 'Keep ' OR label BEGINSWITH 'Restore '")
      app.buttons.matching(pred).allElementsBoundByAccessibilityElement.first(where: \.isHittable)?.tap()
    }
  }
}
