import Foundation
import Testing

@testable import BlurtEngine

/// The developer-mode log records the contextual prompt and the rewrite the
/// transcriber reports its request carried (`DictationTranscript`) rather than
/// rebuilding them after the paste, so the engine needs no provider's field or
/// limits to log them — and cannot log values that never went on the wire.
@Suite("DictationSession prompt log", .timeLimit(.minutes(1)))
struct DictationSessionPromptLogTests {
  /// A transcriber that reports a prompt naming the context it was given.
  private struct Reporting: TranscriberProtocol {
    let base = StubTranscriber(mode: .transcript("Hello world."))

    func transcribe(
      frames: AsyncStream<Data>, sampleRate: Int, context: TranscriptionContext?, rewrite: RewriteMode?
    ) async throws -> DictationTranscript {
      let transcript = try await base.transcribe(
        frames: frames, sampleRate: sampleRate, context: context, rewrite: rewrite
      )
      return DictationTranscript(
        text: transcript.text,
        contextPrompt: "sent after: \(context?.priorText ?? "nothing")",
        rewrite: rewrite
      )
    }

    func warmUp() {
      // No connection to pre-open: the stub never reaches a network.
    }
  }

  private static let field = FocusedFieldContext(
    priorText: "Hi Sam,", selectedText: nil, windowTitle: nil, fieldLabel: nil, security: .ordinary
  )

  @Test("the logged prompt is the one the transcriber reports for the press's context")
  func logsTheReportedPrompt() async {
    let log = RecordedLog()
    let session = makeSession(transcriber: Reporting(), seams: testSeams(field: Self.field, log: log))

    await session.dictate()
    await session.awaitPipeline()

    #expect(log.transcripts.map(\.prompt) == ["sent after: Hi Sam,"])
  }

  @Test("a read that missed its budget logs the prompt the request carried, not one built from the late read")
  func lateReadLogsTheSentPrompt() async throws {
    // The request opened without the field text (`PressContext.pressKnown`),
    // and the read landed afterwards. Rebuilding the prompt from the press's
    // resolved context at the end would log "Hi Sam," — text the request never
    // carried.
    let clock = TestClock()
    let log = RecordedLog()
    let transcriber = Reporting()
    let (seams, hung) = hungFieldSeams(field: Self.field, log: log)
    let session = makeSession(transcriber: transcriber, clock: clock, seams: seams)

    await session.press()
    await clock.waitUntilSleeping(for: DictationSession.contextWaitBudget)
    clock.advance(by: DictationSession.contextWaitBudget)
    try await waitUntil("the request to go out unprimed") {
      await transcriber.base.receivedContexts.count == 1
    }
    hung.signal()
    try await waitUntil("the late read to land") {
      await session.pressContext?.resolved?.priorText == "Hi Sam,"
    }
    await session.release()
    await session.waitForTerminal()

    #expect(log.transcripts.map(\.prompt) == ["sent after: nothing"])
  }

  @Test("the press's rewrite rides the request and is logged as the transcriber reports it")
  func logsThePressRewrite() async {
    let smart = PressStyle(instructions: nil, name: nil, rewrite: .smart)
    let fixture = makeSession(mode: .transcript("Hello world.")) { _ in smart }

    await fixture.session.dictate()
    await fixture.session.awaitPipeline()

    #expect(await fixture.transcriber.receivedRewrites == [.smart])
    #expect(fixture.log.transcripts.map(\.rewrite) == [.smart])
  }
}
