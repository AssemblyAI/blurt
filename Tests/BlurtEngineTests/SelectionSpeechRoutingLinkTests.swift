import Testing

@testable import BlurtEngine

/// A dictation link's toggle (`SelectionSpeechRouting.toggleDictation`): it
/// starts a dictation in its style at rest, and ends whatever is recording.
@Suite("SelectionSpeechRouting dictation links")
struct SelectionSpeechRoutingLinkTests {
  @Test("at rest a link presses in its style, or the main window's with none")
  func pressesAtRest() {
    var routing = SelectionSpeechRouting()
    #expect(routing.toggleDictation(style: "casual-id") == [.forward(.pressInStyle(id: "casual-id"))])
    _ = routing.sessionPhaseChanged(.idle)
    #expect(routing.toggleDictation(style: nil) == [.forward(.press(key: nil))])
  }

  @Test("a second open before the press's first phase arrives still ends it")
  func secondOpenBeforeThePhase() {
    var routing = SelectionSpeechRouting()
    _ = routing.toggleDictation(style: "casual-id")
    #expect(routing.toggleDictation(style: "casual-id") == [.forward(.release)])
  }

  @Test("a second open ends the recording the first started; a transcription is left to finish")
  func secondOpenReleases() {
    var routing = SelectionSpeechRouting()
    _ = routing.toggleDictation(style: "casual-id")
    _ = routing.sessionPhaseChanged(.connecting)
    #expect(routing.toggleDictation(style: "casual-id") == [.forward(.release)])
    _ = routing.sessionPhaseChanged(.recording)
    #expect(routing.toggleDictation(style: "other-id") == [.forward(.release)])
    _ = routing.sessionPhaseChanged(.transcribing)
    #expect(routing.toggleDictation(style: "casual-id").isEmpty)
    // Back at rest, the gate it never armed is synced as after any dictation.
    #expect(routing.sessionPhaseChanged(.idle) == [.syncGateAfterSession])
    #expect(routing.toggleDictation(style: "casual-id") == [.forward(.pressInStyle(id: "casual-id"))])
  }

  @Test("a link ends a tapped ask's recording and frees the gate its key latched")
  func endsAnAsk() {
    var routing = SelectionSpeechRouting()
    _ = routing.press(key: .leftControl, action: .ask, holds: false)
    _ = routing.keyLatched()
    #expect(routing.selectionResolved("Hello there.", id: 1) == [.forward(.pressHandingBack(key: nil))])
    _ = routing.sessionPhaseChanged(.recording)
    #expect(routing.toggleDictation(style: "casual-id") == [.forward(.release), .resetGate])
  }

  @Test("a link stops a tapped read and dictates; a press still deciding ignores it")
  func readAndDeciding() {
    var routing = SelectionSpeechRouting()
    _ = routing.press(key: .leftOption, action: .readAloud, holds: false)
    #expect(routing.toggleDictation(style: "casual-id").isEmpty)
    _ = routing.keyLatched()
    _ = routing.selectionResolved("Hello there.", id: 1)
    #expect(
      routing.toggleDictation(style: "casual-id") == [.stopSpeech, .forward(.pressInStyle(id: "casual-id"))])
  }

  @Test("a second link before .connecting arrives releases a dictation started from speaking")
  func secondOpenFromSpeakingBeforePhase() {
    var routing = SelectionSpeechRouting()
    _ = routing.press(key: .leftOption, action: .readAloud, holds: false)
    _ = routing.keyLatched()
    _ = routing.selectionResolved("Hello there.", id: 1)
    #expect(routing.toggleDictation(style: nil) == [.stopSpeech, .forward(.press(key: nil))])
    #expect(routing.toggleDictation(style: nil) == [.forward(.release)])
  }

  @Test("a second link before .connecting arrives releases a dictation started from working")
  func secondOpenFromWorkingBeforePhase() {
    var routing = SelectionSpeechRouting()
    _ = routing.press(key: .leftControl, action: .rewrite, holds: false)
    _ = routing.keyLatched()
    _ = routing.selectionResolved("Hello there.", id: 1)
    _ = routing.submit(.release)
    _ = routing.sessionPhaseChanged(.handedBack("Make it shorter"))
    #expect(routing.toggleDictation(style: nil) == [.stopJob, .forward(.press(key: nil))])
    #expect(routing.toggleDictation(style: nil) == [.forward(.release)])
  }

  private func expectFreedForDictation(_ routing: inout SelectionSpeechRouting) {
    #expect(!routing.isHandlingPress && !routing.sessionBusy)
    #expect(routing.sessionPhaseChanged(.idle) == [.syncGateAfterSession])
    #expect(routing.toggleDictation(style: nil) == [.forward(.press(key: nil))])
  }

  @Test("cancelling or releasing a deciding press returns to passthrough immediately")
  func cancelledDecidingAllowsLinkAndFreesBusy() {
    var cancelled = SelectionSpeechRouting()
    _ = cancelled.press(key: .leftOption, action: .readAloud, holds: false)
    #expect(cancelled.isHandlingPress)
    #expect(cancelled.submit(.cancel) == [.cancelSelectionRead(id: 1)])
    expectFreedForDictation(&cancelled)

    var released = SelectionSpeechRouting()
    _ = released.press(key: .leftOption, action: .readAloud, holds: false)
    #expect(released.submit(.release) == [.cancelSelectionRead(id: 1)])
    expectFreedForDictation(&released)

    var shortHold = SelectionSpeechRouting()
    _ = shortHold.press(key: .rightOption, action: .rewrite, holds: true)
    _ = shortHold.holdElapsed()
    #expect(shortHold.keyLatched() == [.cancelSelectionRead(id: 1), .resetGate])
    expectFreedForDictation(&shortHold)
  }
}
