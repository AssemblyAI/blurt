import Foundation
import Testing

@testable import BlurtEngine

/// A request that fails while the user is still talking — offline, a refused key,
/// a 5xx at open — ends the recording then, not at key-up (#550). The dictation
/// still fails; it just stops collecting words nobody will transcribe.
@Suite("DictationSession early upload failure", .timeLimit(.minutes(1)))
struct DictationSessionEarlyFailureTests {
  /// The offline case: the request dies within the first second of a dictation.
  private static let offline = URLError(.notConnectedToInternet)

  /// Whether `phase` is the transcription failure the pill shows red.
  private static func isSTTFailure(_ phase: PipelinePhase) -> Bool {
    if case .failed(.sttFailed) = phase {
      return true
    }
    return false
  }

  @Test("a request that fails mid-recording fails the dictation without a key-up")
  func failsWhileRecording() async {
    let fixture = makeSession(mode: .failEarly(Self.offline))

    await fixture.session.press()
    // No release: the failure alone has to end the recording.
    await fixture.session.waitForIdle()

    let phase = await fixture.session.phase
    #expect(Self.isSTTFailure(phase))
    // The capture is thrown away, not kept for a transcript that can't come.
    #expect(await fixture.mic.cancelCaptureCalls == 1)
    // Through `setPhase`, once: `errors.jsonl` gets one entry.
    #expect(fixture.log.failureNames == ["sttFailed"])
    #expect(fixture.log.transcripts.isEmpty)
    #expect(await fixture.injector.inserted.isEmpty)
  }

  @Test("a key refused mid-recording fails as the setup blocker, not a red sttFailed")
  func refusedKeyMidRecordingIsASetupBlocker() async {
    // The likeliest early failure is a refused key: it must route to the key
    // (#553) on this path as on the key-up one, not flash red.
    let fixture = makeSession(mode: .failEarly(TranscriberError.credentialRejected))

    await fixture.session.press()
    await fixture.session.waitForIdle()

    let phase = await fixture.session.phase
    #expect(phase == .failed(.apiKeyRejected))
    #expect(phase.setupBlocker == .apiKeyRejected)
    #expect(await fixture.mic.cancelCaptureCalls == 1)
    #expect(fixture.log.failureNames == ["apiKeyRejected"])
  }

  @Test("the held key's eventual key-up neither stops the mic again nor logs a second failure")
  func lateReleaseIsInert() async {
    let fixture = makeSession(mode: .failEarly(Self.offline))
    await fixture.session.press()
    await fixture.session.waitForIdle()

    // The key-up of the press that was still held when the request failed.
    await fixture.session.release()

    let phase = await fixture.session.phase
    #expect(Self.isSTTFailure(phase))
    #expect(await fixture.mic.startCalls == 1)
    #expect(await fixture.mic.stopCalls == 1)
    #expect(fixture.log.failureNames == ["sttFailed"])
  }

  @Test("a request that fails after release is still reported by the release path, once")
  func failureAfterReleaseIsUnchanged() async {
    // `.throwError` drains the feed first, so it can only fail once the key is up.
    let fixture = makeSession(mode: .throwError(Self.offline))

    await fixture.session.dictate()

    let phase = await fixture.session.phase
    #expect(Self.isSTTFailure(phase))
    #expect(await fixture.mic.cancelCaptureCalls == 0)
    #expect(fixture.log.failureNames == ["sttFailed"])
  }

  /// The trigger gate's half, in values: the key tap answers a terminal phase
  /// with `syncAfterTerminalPhase` (`DictationKeyRouter.reset`), so the key still
  /// held when the failure lands routes to nothing when it comes up — and the
  /// press after that starts a dictation normally.
  @Test("a failure with the key still held clears the gate, so its key-up starts nothing")
  func heldKeyUpStartsNothing() {
    let key = TriggerKey.rightCommand
    var gate = DictationKeyRouter(keys: [key.keyCode])
    var routing = SelectionSpeechRouting()
    #expect(gate.handle(.down(key.keyCode), at: .zero) == .start)
    #expect(routing.press(key: key, action: .dictate, holds: true) == [.forward(.press(key: key))])
    #expect(routing.sessionPhaseChanged(.recording).isEmpty)

    let failed = PipelinePhase.failed(.sttFailed(underlying: Self.offline))
    #expect(routing.sessionPhaseChanged(failed) == [.syncGateAfterSession])
    // The reset reports the held recording as discarded; the host's
    // `cancelRecording` for it is a no-op on a session already at `.failed`.
    let discarded = gate.reset()
    #expect(discarded)

    #expect(gate.handle(.up(key.keyCode), at: .seconds(1)) == .ignore)
    #expect(gate.handle(.down(key.keyCode), at: .seconds(3)) == .start)
  }
}
