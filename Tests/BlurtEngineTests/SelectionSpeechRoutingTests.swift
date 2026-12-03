import Foundation
import Testing

@testable import BlurtEngine

@Suite("SelectionSpeechRouting")
struct SelectionSpeechRoutingTests {
  /// A read-aloud press: left ⌥, tap-only unless `holds`.
  private func read(_ routing: inout SelectionSpeechRouting, holds: Bool = false) -> [SelectionSpeechRouting.Action] {
    routing.press(key: .leftOption, action: .readAloud, holds: holds)
  }

  /// A tapped read whose selection, "Hello there.", is being spoken.
  private func speaking(_ routing: inout SelectionSpeechRouting) {
    _ = read(&routing)
    _ = routing.keyLatched()
    _ = routing.selectionResolved("Hello there.", id: routing.nextReadID)
  }

  // MARK: - Dictation

  @Test("a dictating key's commands go straight to the session, with no selection read")
  func dictationPassesThrough() {
    var routing = SelectionSpeechRouting()
    #expect(routing.press(key: .rightOption, action: .dictate, holds: true) == [.forward(.press(key: .rightOption))])
    for command in [DictationSession.Command.release, .cancel, .cancelRecording] {
      #expect(routing.submit(command) == [.forward(command)])
    }
  }

  @Test("a key turned off mid-press dictates, as it was bound to")
  func offDictates() {
    var routing = SelectionSpeechRouting()
    #expect(routing.press(key: .function, action: .off, holds: false) == [.forward(.press(key: .function))])
  }

  @Test("a dictation's terminal phase syncs the gate only while commands go to the session")
  func terminalPhaseSync() {
    var routing = SelectionSpeechRouting()
    #expect(routing.sessionPhaseChanged(.idle) == [.syncGateAfterSession])
    _ = read(&routing)
    #expect(routing.sessionPhaseChanged(.idle).isEmpty)
    _ = routing.keyLatched()
    _ = routing.selectionResolved("Hi.", id: 2)
    #expect(routing.sessionPhaseChanged(.idle).isEmpty)
  }

  // MARK: - Read aloud

  @Test("a tap reads the selection once the tap lands, freeing the gate; the next press stops it")
  func tapReads() {
    var routing = SelectionSpeechRouting()
    #expect(read(&routing) == [.readSelection(id: 1)])
    #expect(routing.selectionResolved("Hello there.", id: 1).isEmpty)
    #expect(routing.keyLatched() == [.speak("Hello there."), .resetGate])
    // The read key's next press stops it and clears the gate that press armed.
    #expect(read(&routing) == [.stopSpeech, .resetGate])
    // That stop already moved on, so a late finish is nothing.
    #expect(routing.speechFinished().isEmpty)
  }

  @Test("pressing the dictation key during a tapped read stops it and dictates")
  func dictationKeyInterruptsRead() {
    var routing = SelectionSpeechRouting()
    speaking(&routing)
    #expect(
      routing.press(key: .rightCommand, action: .dictate, holds: true)
        == [.stopSpeech, .forward(.press(key: .rightCommand))])
    #expect(routing.submit(.release) == [.forward(.release)])
  }

  @Test("a tap that lands before the selection read returns still reads it")
  func tapBeforeRead() {
    var routing = SelectionSpeechRouting()
    _ = read(&routing)
    #expect(routing.keyLatched().isEmpty)
    #expect(routing.selectionResolved("Hello there.", id: 1) == [.speak("Hello there."), .resetGate])
  }

  @Test("⌘C over a selection reads nothing, before or after the selection read returns")
  func comboReadsNothing() {
    var routing = SelectionSpeechRouting()
    _ = read(&routing)
    #expect(routing.submit(.cancel) == [.cancelSelectionRead(id: 1)])
    #expect(routing.selectionResolved("Hello there.", id: 1).isEmpty)

    _ = read(&routing)
    #expect(routing.selectionResolved("Hello there.", id: 2).isEmpty)
    #expect(routing.submit(.cancel).isEmpty)
    #expect(routing.keyLatched().isEmpty)
    #expect(routing.press(key: .rightCommand, action: .dictate, holds: true) == [.forward(.press(key: .rightCommand))])
  }

  @Test("a holdable read key reads once held past the delay, and stops when let go")
  func holdReads() {
    var routing = SelectionSpeechRouting()
    #expect(read(&routing, holds: true) == [.readSelection(id: 1), .startHoldTimer])
    _ = routing.selectionResolved("Hello there.", id: 1)
    #expect(routing.holdElapsed() == [.speak("Hello there.")])
    #expect(routing.submit(.release) == [.stopSpeech])
  }

  @Test("a hold that outlasts a slow selection read reads as soon as the read returns")
  func holdBeforeRead() {
    var routing = SelectionSpeechRouting()
    _ = read(&routing, holds: true)
    #expect(routing.holdElapsed().isEmpty)
    #expect(routing.selectionResolved("Hello there.", id: 1) == [.speak("Hello there.")])
  }

  @Test("let go of before the hold delay in hold-only mode, a read key does nothing")
  func quickReleaseUnderHold() {
    var routing = SelectionSpeechRouting()
    _ = read(&routing, holds: true)
    _ = routing.selectionResolved("Hello there.", id: 1)
    #expect(routing.submit(.release).isEmpty)
    #expect(routing.holdElapsed().isEmpty)
  }

  @Test("a hold released before the gate's threshold keeps the read playing, and frees the gate")
  func shortHoldLatches() {
    var routing = SelectionSpeechRouting()
    _ = read(&routing, holds: true)
    _ = routing.selectionResolved("Hello there.", id: 1)
    _ = routing.holdElapsed()
    #expect(routing.keyLatched() == [.resetGate])
    #expect(read(&routing, holds: true) == [.stopSpeech, .resetGate])
  }

  @Test("with nothing selected a read key does nothing, and clears the gate it holds")
  func nothingSelected() {
    var routing = SelectionSpeechRouting()
    _ = read(&routing)
    #expect(routing.selectionResolved(nil, id: 1) == [.resetGate])
    // Already let go: the gate is idle, so there's nothing to clear.
    _ = read(&routing)
    #expect(routing.submit(.release) == [.cancelSelectionRead(id: 2)])
    #expect(routing.selectionResolved(nil, id: 2).isEmpty)
  }

  @Test("a tapped twice before the selection read returns reads nothing")
  func doubleTapBeforeRead() {
    var routing = SelectionSpeechRouting()
    _ = read(&routing)
    _ = routing.keyLatched()
    #expect(routing.submit(.release) == [.cancelSelectionRead(id: 1)])
    #expect(routing.selectionResolved("Hello there.", id: 1).isEmpty)
  }

  @Test("a read that ends on its own clears the gate silently")
  func readEndsOnItsOwn() {
    var routing = SelectionSpeechRouting()
    speaking(&routing)
    #expect(routing.speechFinished() == [.resetGate])
    #expect(routing.submit(.release) == [.forward(.release)])
  }

  @Test("a recovery reset while speaking stops the read and still reaches the session")
  func recoveryWhileSpeaking() {
    var routing = SelectionSpeechRouting()
    speaking(&routing)
    #expect(routing.submit(.cancelRecording) == [.stopSpeech, .forward(.cancelRecording)])
  }

  @Test("the dictation key pressed while a let-go read is still out dictates, and the read decides nothing")
  func dictationWhileEndedReadOut() {
    var routing = SelectionSpeechRouting()
    _ = read(&routing, holds: true)
    #expect(routing.submit(.release) == [.cancelSelectionRead(id: 1)])
    #expect(
      routing.press(key: .rightCommand, action: .dictate, holds: true)
        == [.forward(.press(key: .rightCommand))])
    #expect(routing.selectionResolved("Hello there.", id: 1).isEmpty)
    #expect(routing.submit(.release) == [.forward(.release)])
  }

  @Test("a read pressed again while the last one's read is still out is decided by its own read")
  func repressWhileEndedReadOut() {
    var routing = SelectionSpeechRouting()
    _ = read(&routing)
    #expect(routing.submit(.cancel) == [.cancelSelectionRead(id: 1)])
    #expect(read(&routing) == [.readSelection(id: 2)])
    // The cancelled press's read lands first and is dropped, nil or not.
    #expect(routing.selectionResolved(nil, id: 1).isEmpty)
    #expect(routing.selectionResolved("Hello there.", id: 2).isEmpty)
    #expect(routing.keyLatched() == [.speak("Hello there."), .resetGate])
  }

  @Test("an older read resolving after a newer press still cannot replace or drop the newer read")
  func outOfOrderSelectionReads() {
    var routing = SelectionSpeechRouting()
    #expect(read(&routing) == [.readSelection(id: 1)])
    #expect(routing.submit(.cancel) == [.cancelSelectionRead(id: 1)])
    #expect(read(&routing) == [.readSelection(id: 2)])
    #expect(routing.keyLatched().isEmpty)
    #expect(routing.selectionResolved("Fresh", id: 2) == [.speak("Fresh"), .resetGate])
    #expect(routing.selectionResolved("Stale", id: 1).isEmpty)
  }

  @Test("a recovery reset while a read is out drops that read, so the next press is decided by its own")
  func recoveryResetWhileReadOut() {
    var routing = SelectionSpeechRouting()
    _ = read(&routing)
    #expect(routing.submit(.cancelRecording) == [.cancelSelectionRead(id: 1), .forward(.cancelRecording)])
    #expect(read(&routing) == [.readSelection(id: 2)])
    // The reset press's read lands first, empty, and is dropped rather than
    // abandoning the new press.
    #expect(routing.selectionResolved(nil, id: 1).isEmpty)
    #expect(routing.selectionResolved("Hello there.", id: 2).isEmpty)
    #expect(routing.keyLatched() == [.speak("Hello there."), .resetGate])
  }

  @Test("a stale selection result after the press resolved is ignored")
  func staleSelection() {
    var routing = SelectionSpeechRouting()
    _ = read(&routing)
    _ = routing.selectionResolved(nil, id: 1)
    #expect(routing.selectionResolved("late", id: 1).isEmpty)
  }
}
