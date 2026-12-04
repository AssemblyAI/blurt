import Foundation
import Testing

@testable import BlurtEngine

/// A capture that ends on its own mid-dictation (issue #551): the session
/// releases it — the words before the drop are still sent and pasted — and
/// ends saying which device went, instead of a `● REC` pill over a dead mic.
@Suite("DictationSession capture interruption", .timeLimit(.minutes(1)))
struct DictationSessionInterruptionTests {
  static let airPodsGone = CaptureInterruption(reason: .deviceDisconnected, deviceName: "AirPods Pro")

  /// The interruption a phase reports, and whether it says the recording was
  /// sent — or nil. `BlurtError`'s `==` ignores payloads, so they are read out.
  static func noted(in phase: PipelinePhase) -> (CaptureInterruption, sent: Bool)? {
    guard case .failed(.audioCaptureFailed(let underlying as MicCaptureError)) = phase,
      case let .captureInterrupted(interruption, sentRecording) = underlying
    else {
      return nil
    }
    return (interruption, sentRecording)
  }

  @Test("an interruption releases the recording, pastes it, and names the device")
  func interruptionReleasesAndNotes() async {
    let fixture = makeSession(mode: .transcript("The first half."))
    await fixture.session.press()

    await fixture.mic.interrupt(Self.airPodsGone)
    await fixture.session.waitForIdle()

    #expect(await fixture.mic.stopCalls == 1, "released, not cancelled")
    #expect(await fixture.mic.cancelCaptureCalls == 0)
    #expect(await fixture.injector.inserted == ["The first half."])
    let phase = await fixture.session.phase
    let noted = Self.noted(in: phase)
    #expect(noted?.0 == Self.airPodsGone)
    #expect(noted?.sent == true)
    #expect(phase.overlayState.pillNotice?.text == "AirPods Pro disconnected — sent what was recorded")
    // Logged as a failure, so the developer log tells a drop from a key-up.
    #expect(fixture.log.failureNames == ["audioCaptureFailed"])
  }

  @Test("too little audio before the drop: the notice makes no claim it was sent")
  func tooShortBeforeDropSaysSo() async {
    let fixture = makeSession(mode: .transcript("unused"))
    await fixture.mic.setPCM(Data(count: 6))
    await fixture.session.press()

    await fixture.mic.interrupt(Self.airPodsGone)
    await fixture.session.waitForIdle()

    #expect(await fixture.injector.inserted.isEmpty)
    let phase = await fixture.session.phase
    #expect(Self.noted(in: phase)?.sent == false)
  }

  @Test("an interruption after the user's own release changes nothing")
  func lateInterruptionIsIgnored() async {
    let fixture = makeSession(mode: .transcript("Done."))
    await fixture.session.dictate()

    await fixture.mic.interrupt(Self.airPodsGone)

    #expect(await fixture.session.phase == .pasted)
    #expect(await fixture.mic.stopCalls == 1)
  }

  /// The per-press guard (`CaptureWatch.capture`): a report from the first
  /// capture, still in flight when the user released and pressed again, must
  /// not end the second (#574).
  @Test("a report from an earlier capture can't end the next one")
  func staleReportIsIgnored() async {
    let fixture = makeSession(mode: .transcript("Second."))
    await fixture.session.dictate()
    await fixture.session.press()
    #expect(await fixture.mic.interruptionRegistrations == 2)

    await fixture.mic.interrupt(Self.airPodsGone, registration: 0)

    #expect(await fixture.session.phase == .recording)
    #expect(await fixture.mic.stopCalls == 1, "only the first dictation's release")
    // The live capture's own report still ends it — the stale one was guarded,
    // not lost with a handler the stub had dropped.
    await fixture.mic.interrupt(Self.airPodsGone, registration: 1)
    await fixture.session.waitForIdle()
    #expect(Self.noted(in: await fixture.session.phase)?.0 == Self.airPodsGone)
  }

  @Test("the note ends with its dictation: the next one pastes as usual")
  func noteEndsWithItsDictation() async {
    let fixture = makeSession(mode: .transcript("Again."))
    await fixture.session.press()
    await fixture.mic.interrupt(Self.airPodsGone)
    await fixture.session.waitForIdle()
    #expect(Self.noted(in: await fixture.session.phase) != nil)

    await fixture.session.dictate()

    #expect(await fixture.session.phase == .pasted)
  }

  @Test("a hand-back keeps its transcript: the host still gets the words")
  func handBackKeepsItsPhase() async {
    let fixture = makeSession(mode: .transcript("Summarize this."))
    await fixture.session.press(handingBack: true)

    await fixture.mic.interrupt(Self.airPodsGone)
    await fixture.session.waitForIdle()

    #expect(await fixture.session.phase == .handedBack("Summarize this."))
  }
}
