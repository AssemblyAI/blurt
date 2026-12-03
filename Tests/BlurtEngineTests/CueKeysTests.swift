import Testing

@testable import BlurtEngine

/// Which key's voice each cue plays in (`CueKeys`): a start in the last
/// key pressed, a stop in its start's, and which keys a route change reloads.
@Suite("CueKeys")
struct CueKeysTests {
  /// Right ⌘ dictates and left ⌥ reads aloud, as an untouched install binds
  /// them; every other key is off.
  private static let untouched = TriggerKeyBindings(boundKeyCode: 54, choicesRaw: "", activationRaw: "")

  @Test("before any press, the bound key's voice")
  func boundKeyFirst() {
    var keys = CueKeys(bound: .rightCommand)
    #expect(keys.pressed == .rightCommand)
    #expect(keys.key(for: .began) == .rightCommand)
  }

  @Test("a recording's stop plays in its start's voice, whatever is pressed meanwhile")
  func recordingStopMatchesStart() {
    var keys = CueKeys(bound: .rightCommand)
    keys.keyPressed(.rightOption)
    #expect(keys.key(for: .began) == .rightOption)
    keys.keyPressed(.leftOption)
    #expect(keys.key(for: .ended) == .rightOption)
    // Done: a stop with no start of its own takes the last key pressed.
    #expect(keys.key(for: .ended) == .leftOption)
  }

  @Test("a read's stop plays in its start's voice, apart from a recording's")
  func readStopMatchesStart() {
    var keys = CueKeys(bound: .rightCommand)
    keys.keyPressed(.leftOption)
    #expect(keys.speechStarted() == .leftOption)
    keys.keyPressed(.rightCommand)
    #expect(keys.key(for: .began) == .rightCommand)
    #expect(keys.speechEnded() == .leftOption)
    #expect(keys.key(for: .ended) == .rightCommand)
    #expect(keys.speechEnded() == .rightCommand)
  }

  @Test("a route change reloads the keys that record, the keys that speak, or both")
  func reloads() {
    let both = CueReprimeSchedule.Reloads(dictation: true, readAloud: true)
    let dictation = CueReprimeSchedule.Reloads(dictation: true, readAloud: false)
    let readAloud = CueReprimeSchedule.Reloads(dictation: false, readAloud: true)

    #expect(CueKeys.keys(reloading: .neither, bindings: Self.untouched).isEmpty)
    #expect(CueKeys.keys(reloading: readAloud, bindings: Self.untouched) == [.leftOption])
    #expect(!CueKeys.keys(reloading: dictation, bindings: Self.untouched).contains(.leftOption))
    #expect(CueKeys.keys(reloading: dictation, bindings: Self.untouched).contains(.rightCommand))
    #expect(CueKeys.keys(reloading: both, bindings: Self.untouched) == TriggerKey.allCases)
    // An ask both records and speaks.
    let asking = TriggerKeyBindings(boundKeyCode: 54, choicesRaw: #"{"59":"ask"}"#, activationRaw: "")
    #expect(CueKeys.keys(reloading: readAloud, bindings: asking).contains(.leftControl))
    #expect(CueKeys.keys(reloading: dictation, bindings: asking).contains(.leftControl))
  }
}
