import Testing

@testable import BlurtEngine

/// How a transcript's speakers are named and ordered for the host to colour.
@Suite("SpeakerTurn labels")
struct SpeakerTurnLabelTests {
  @Test("a speaker reads as Speaker A, an unattributed one as Unknown speaker, in any case")
  func names() {
    #expect(SpeakerTurn.displayName(of: "A") == "Speaker A")
    #expect(SpeakerTurn.displayName(of: "UNKNOWN") == "Unknown speaker")
    #expect(SpeakerTurn.displayName(of: "unknown") == "Unknown speaker")
  }

  @Test("speakers are ordered by first appearance; unattributed and unlabelled turns take no place")
  func order() {
    let turns = [
      SpeakerTurn(speaker: "B", text: "Hi."),
      SpeakerTurn(speaker: "UNKNOWN", text: "Mm."),
      SpeakerTurn(speaker: "A", text: "Hey."),
      SpeakerTurn(speaker: nil, text: "Plain."),
      SpeakerTurn(speaker: "B", text: "So."),
      SpeakerTurn(speaker: "C", text: "Yes."),
    ]

    #expect(SpeakerTurn.speakerOrder(in: turns) == ["B": 0, "A": 1, "C": 2])
    #expect(SpeakerTurn.speakerOrder(in: []).isEmpty)
  }
}
