import Testing

@testable import BlurtEngine

/// Steps the read and ask suites share: a read still out when its press has
/// already ended, which only the read's own id may decide.
extension SelectionSpeechRouting {
  /// A held press (its read, id 1, still out) let go past the gate's
  /// threshold: the release cancels the read, the dictation key then
  /// dictates, and the read landing late decides nothing.
  mutating func expectDictationOverEndedRead(
    resolving selection: String, sourceLocation: SourceLocation = #_sourceLocation
  ) {
    #expect(submit(.release) == [.cancelSelectionRead(id: 1)], sourceLocation: sourceLocation)
    #expect(
      press(key: .rightCommand, action: .dictate, holds: true) == [.forward(.press(key: .rightCommand))],
      sourceLocation: sourceLocation)
    #expect(selectionResolved(selection, id: 1).isEmpty, sourceLocation: sourceLocation)
  }

  /// Read 1 dropped and read 2 out: read 1 lands first, empty, and is
  /// ignored; read 2's selection is what the latch speaks.
  mutating func expectSecondReadDecides(sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(selectionResolved(nil, id: 1).isEmpty, sourceLocation: sourceLocation)
    #expect(selectionResolved("Hello there.", id: 2).isEmpty, sourceLocation: sourceLocation)
    #expect(keyLatched() == [.speak("Hello there."), .resetGate], sourceLocation: sourceLocation)
  }
}
