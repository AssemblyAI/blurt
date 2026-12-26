import XCTest

extension BlurtKeyboardFlows {
  private func centerCoordinate(of element: XCUIElement) -> XCUICoordinate {
    let origin = element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    return app.coordinate(withNormalizedOffset: .zero).withOffset(
      CGVector(dx: origin.screenPoint.x - app.frame.minX, dy: origin.screenPoint.y - app.frame.minY)
    )
  }

  func testRapidDictationPresses() {
    prepareField(["-BlurtProbeText", "Rapid"])
    if let key = ProcessInfo.processInfo.environment["BLURT_DEBUG_API_KEY"], !key.isEmpty {
      app.launchEnvironment["BLURT_DEBUG_API_KEY"] = key
    }
    app.launch()
    KeyboardMeasure.bringUpBlurt(app)

    let mic = micKey(labelled: "Start dictation")
    check(mic.waitForExistence(timeout: 5), "mic ready before rapid dictation presses")
    // Allow initial keyboard appearance & WebKit warm-up to settle just like `testFlows`.
    Thread.sleep(forTimeInterval: 1.0)
    let micCenter = centerCoordinate(of: mic)
    let cancel = app.buttons["Cancel dictation"].firstMatch
    let stop = micKey(labelled: "Finish dictation")

    // 1. Rapid start -> immediate cancel cycles (preempting startup / early recording).
    for cycle in 1...3 {
      micCenter.tap()
      check(cancel.waitForExistence(timeout: 3), "rapid cancel cycle \(cycle): cancel appears")
      centerCoordinate(of: cancel).tap()
      check(mic.waitForExistence(timeout: 3), "rapid cancel cycle \(cycle): returns to idle immediately")
    }

    // 2. Rapid back-to-back start -> live recording -> finish -> settle -> immediate restart.
    var startLatenciesMs: [Int] = []
    for cycle in 1...5 {
      let tapAt = ContinuousClock.now
      micCenter.tap()
      check(stop.waitForExistence(timeout: 4), "rapid dictation cycle \(cycle): reaches recording")
      let elapsed = tapAt.duration(to: .now)
      let ms = Int(elapsed.components.seconds * 1_000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
      startLatenciesMs.append(ms)
      // Wait just long enough to cross minPCMBytes (~300 ms), then finish immediately.
      Thread.sleep(forTimeInterval: 0.45)
      micCenter.tap()
      check(mic.waitForExistence(timeout: 12), "rapid dictation cycle \(cycle): settles back to idle")
    }

    // 3. Final start -> live recording -> cancel confirms keyboard remains healthy after rapid cycles.
    micCenter.tap()
    check(stop.waitForExistence(timeout: 4), "post-rapid cycle still reaches recording cleanly")
    centerCoordinate(of: cancel).tap()
    check(mic.waitForExistence(timeout: 3), "post-rapid cancel returns to idle cleanly")
    print("FLOW-OK: rapid start-to-recording latencies (ms): \(startLatenciesMs)")
  }
}
