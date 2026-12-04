import Foundation
import Testing

@testable import BlurtEngine

/// A press refused while the last dictation transcribes must not restyle it:
/// the style is resolved on the press's own turn, past the session's guard.
@Suite("Press style across a refused press", .timeLimit(.minutes(1)))
struct PressStyleRaceTests {
  @Test("the Recent row names the style its own press resolved, not a refused later one's")
  func refusedPressKeepsTheStyle() async {
    let casual = PressStyle(instructions: "keep it breezy", name: "Casual", rewrite: .fast)
    let formal = PressStyle(instructions: "no contractions", name: "Formal", rewrite: .fast)
    let transcriber = GatedTranscriber(text: "Hello world.")
    let styleForKey: @Sendable (PressStyle.Source) -> PressStyle = { $0 == .key(.rightOption) ? casual : formal }
    let session = makeSession(transcriber: transcriber, pressStyle: styleForKey)

    await session.press(key: .rightOption)
    await session.release()
    await transcriber.waitUntilStarted()
    // Refused: the dictation above is still transcribing.
    await session.press(key: .function)
    await transcriber.allowToFinish()
    await session.waitForTerminal()

    #expect(await session.recentDictations.entries.map(\.style) == ["Casual"])
  }

  @Test("a link's press resolves the style it names, through the submitted command too")
  func linkPressNamesItsStyle() async {
    let casual = PressStyle(instructions: "keep it breezy", name: "Casual", rewrite: .fast)
    let styleForSource: @Sendable (PressStyle.Source) -> PressStyle = { $0 == .style(id: "casual") ? casual : .base }
    let transcriber = StubTranscriber(mode: .transcript("Hello world."))
    let session = makeSession(transcriber: transcriber, pressStyle: styleForSource)

    let stream = await session.phaseStream()
    session.submit(.pressInStyle(id: "casual"))
    session.submit(.release)
    // The stream opens on `.idle`: wait for the dictation's own end.
    for await phase in stream where phase.isTerminal && phase != .idle { break }

    #expect(await session.recentDictations.entries.map(\.style) == ["Casual"])
  }
}
