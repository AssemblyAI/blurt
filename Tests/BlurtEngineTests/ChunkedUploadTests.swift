import Foundation
import Testing

@testable import AssemblyAI
@testable import BlurtEngine

@Suite("Chunked upload", .timeLimit(.minutes(1)))
struct ChunkedUploadTests {
  @Test("the request opens at press and streams, rather than waiting for release")
  func requestOpensAtPress() async {
    // The entire point of the change: if the request only opened at release, the
    // upload would sit on the wait the user feels. Reaching `waitUntilEntered()`
    // at all is the assertion — the transcriber was called while the session is
    // still recording, and nothing has been released, stopped, or awaited.
    let probe = UploadProbe(transcript: "Hello world.")
    let session = makeSession(transcriber: probe)

    await session.press()
    #expect(await session.phase == .recording)
    await probe.waitUntilEntered()
  }

  @Test("the frame feed ends at release, which is what completes the body")
  func framesEndAtRelease() async {
    let probe = UploadProbe(transcript: "Hello world.")
    let session = makeSession(transcriber: probe)

    await session.press()
    await probe.waitUntilEntered()
    // The producer is parked on the feed: the recording is still open, so the
    // body cannot have been closed yet. (It is no longer the `config` part that
    // is outstanding — that one leads the body now — but the closing boundary.)
    #expect(probe.framesFinished == false)

    await session.release()
    await session.waitForTerminal()

    // Release ended the feed, which is what lets the request complete.
    #expect(probe.framesFinished)
    #expect(await session.phase == .pasted)
  }

  @Test("a cancel while recording abandons the in-flight request")
  func cancelWhileRecordingAbandonsUpload() async {
    let probe = UploadProbe(transcript: "Hello world.")
    let injector = StubInjector()
    let session = makeSession(transcriber: probe, injector: injector)

    await session.press()
    await probe.waitUntilEntered()
    await session.cancel()
    await session.waitForTerminal()

    #expect(await session.phase == .cancelled)
    // The request was cancelled, not completed: nothing was pasted, and the
    // transcript the probe would have returned never arrived.
    #expect(await injector.inserted.isEmpty)
    #expect(probe.completions == 0)
  }

  @Test("a cancel during transcribing cancels the request, not just the wait")
  func cancelDuringTranscribingCancelsUpload() async {
    // The window after release and before the response: the feed has ended and
    // the request is waiting on inference. Cancelling the pipeline only abandons
    // the *wait* — awaiting a `Task`'s value is not cancellation-aware — so the
    // request has to be cancelled by name or it runs to completion and
    // transcribes a dictation the user dismissed.
    let probe = UploadProbe(transcript: "Hello world.", holdsBeforeReturning: true)
    let session = makeSession(transcriber: probe)

    await session.press()
    await session.release()
    await probe.waitUntilHolding()
    #expect(await session.phase == .transcribing)

    await session.cancel()
    #expect(await session.phase == .cancelled)
    probe.allowToFinish()
    await session.awaitPipeline()
    // The pipeline abandons the request rather than joining it, so the request
    // resumes on its own task: wait for it to record what it saw.
    await probe.waitUntilSampled()

    #expect(probe.sawCancellation)
  }

  @Test("a too-short clip abandons the request instead of completing it")
  func tooShortClipAbandonsUpload() async {
    let mic = StubMicCapture()
    // Below `minPCMBytes` — an accidental tap. The request is already open and
    // carrying those bytes, so the guard has to abandon it rather than let it
    // finish and earn a 400.
    await mic.setPCM(Data(count: 8))
    let probe = UploadProbe(transcript: "Hello world.")
    let injector = StubInjector()
    let session = makeSession(transcriber: probe, mic: mic, injector: injector)

    await session.dictate()

    #expect(await session.phase == .idle)
    #expect(await injector.inserted.isEmpty)
    #expect(probe.completions == 0)
  }

  @Test("a cancel during the context wait stays cancelled, not repainted as a failure")
  func cancelDuringContextWaitStaysCancelled() async {
    // `setPhase` clears `upload` on any terminal phase, so a cancel landing
    // while the pipeline is waiting on the request leaves that task to resume,
    // find no handle, and — before this guard — repaint the user's own cancel as
    // a red failure with a developer-mode error entry. The context read blocks
    // for the whole test, which holds the *upload* inside its own context wait
    // (`startUpload`, not the release path, since `config` leads the body now)
    // and so holds the pipeline in that window deterministically.
    let log = RecordedLog()
    let (seams, release) = hungFieldSeams(log: log)
    let session = makeSession(transcriber: UploadProbe(transcript: "Hello world."), seams: seams)

    await session.press()
    await session.release()
    #expect(await session.phase == .transcribing)
    await session.cancel()
    #expect(await session.phase == .cancelled)

    release.signal()
    await session.awaitPipeline()

    // The user's cancel is what stands, and nothing is logged as broken.
    #expect(await session.phase == .cancelled)
    #expect(log.failures.isEmpty)
  }

  @Test("a request that fails without using the context still leaves it resolved")
  func contextSurvivesAnEarlyRequestFailure() async throws {
    // The context used to be populated as a side effect of the request reaching
    // its config part — pulled out of the session by the body producer. A
    // request that failed earlier (an early 401, a torn-down pipe) therefore
    // left the paste separator and the developer-mode error log believing the
    // dictation had no focused field at all. Now the release path resolves and
    // pushes it, so the failure is logged with what was actually captured.
    let log = RecordedLog()
    let session = makeSession(
      transcriber: FailsBeforeContext(),
      seams: testSeams(
        field: FocusedFieldContext(
          priorText: "Dear Sam,", selectedText: nil, windowTitle: nil, fieldLabel: nil, security: .ordinary
        ),
        log: log
      )
    )

    await session.dictate()

    let failure = try #require(log.failures.first)
    #expect(failure.context?.priorText == "Dear Sam,")
  }
}
