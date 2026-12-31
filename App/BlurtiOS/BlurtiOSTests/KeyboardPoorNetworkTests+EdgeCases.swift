import AssemblyAI
import BlurtEngine
import Foundation
import Testing

@testable import BlurtiOSCore

extension KeyboardPoorNetworkTests {
  nonisolated private struct PreviewDropTranscriber: TranscriberProtocol {
    let text: String

    func transcribe(
      frames: AsyncStream<Data>, sampleRate: Int, context: TranscriptionContext?, rewrite: RewriteMode?
    ) async -> DictationTranscript {
      await transcribe(frames: frames, sampleRate: sampleRate, context: context, rewrite: rewrite, preview: nil)
    }

    func transcribe(
      frames: AsyncStream<Data>,
      sampleRate _: Int,
      context _: TranscriptionContext?,
      rewrite _: RewriteMode?,
      preview: (@Sendable (String) async -> Void)?
    ) async -> DictationTranscript {
      var seenFrames = 0
      for await _ in frames {
        seenFrames += 1
        if seenFrames == 1 {
          await preview?("Half")
        } else if seenFrames == 2 {
          // Simulates mid-speech preview socket drop clearing draft text while
          // audio keeps buffering for the fallback request.
          await preview?("")
        }
      }
      return DictationTranscript(text: text)
    }

    func warmUp() {
      // No-op stub warm-up.
    }
  }

  nonisolated private struct DelayedFailureTranscriber: TranscriberProtocol {
    let gate: AsyncStream<Void>
    let error: any Error

    func transcribe(
      frames: AsyncStream<Data>, sampleRate _: Int, context _: TranscriptionContext?, rewrite _: RewriteMode?
    ) async throws -> DictationTranscript {
      for await _ in frames {
        // Drain audio until Finish.
      }
      for await _ in gate {
        break
      }
      throw error
    }

    func warmUp() {
      // No-op stub warm-up.
    }
  }

  @Test("DNS, TLS, and 5xx HTTP errors each map to specific actionable keyboard status copy")
  func dnsTLSAndServerErrorsMapCleanly() async {
    let cases: [(any Error, String)] = [
      (URLError(.internationalRoamingOff), "No internet connection. Try again."),
      (URLError(.cannotFindHost), "Connection lost. Try again."),
      (URLError(.dnsLookupFailed), "Connection lost. Try again."),
      (URLError(.cannotConnectToHost), "Connection lost. Try again."),
      (URLError(.secureConnectionFailed), "Connection lost. Try again."),
      (URLError(.serverCertificateUntrusted), "Connection lost. Try again."),
      (AssemblyAIError.http(status: 500, message: nil), "Service temporarily unavailable. Try again."),
      (AssemblyAIError.http(status: 502, message: nil), "Service temporarily unavailable. Try again."),
      (AssemblyAIError.http(status: 504, message: nil), "Service temporarily unavailable. Try again."),
    ]
    for (error, expected) in cases {
      await assertFailureMessage(for: error, equals: expected)
    }
  }

  @Test("user can cancel cleanly after Slow connection… appears and immediately dictate again")
  func cancelDuringSlowProcessingResetsState() async {
    let clock = KeyboardRecordingTests.WatchdogClock()
    let recorder = KeyboardRecordingTests.Recorder()
    let (gate, _) = AsyncStream.makeStream(of: Void.self)
    var outcomes = 0
    let recording = KeyboardRecording(recorder: recorder, now: clock.now, sleep: clock.sleep) { _ in
      outcomes += 1
    }
    recording.begin(transcriber: SlowTranscriber(gate: gate, text: "Late"), style: .base) {
      TranscriptionContext(appName: nil, priorText: nil)
    }
    recorder.speak()
    recording.finish()
    await clock.tick(by: .seconds(5))
    #expect(recording.isSlowConnection)

    recording.cancel()
    #expect(!recording.isSlowConnection)
    #expect(outcomes == 0)
  }

  @Test("slow processing escalates at 5 s and times out cleanly at 60 s")
  func slowProcessingHitsHardTimeout() async {
    let clock = KeyboardRecordingTests.WatchdogClock()
    let recorder = KeyboardRecordingTests.Recorder()
    let (gate, _) = AsyncStream.makeStream(of: Void.self)
    var failure: String?
    let recording = KeyboardRecording(recorder: recorder, now: clock.now, sleep: clock.sleep) { outcome in
      if case .failed(let message) = outcome { failure = message }
    }
    recording.begin(transcriber: SlowTranscriber(gate: gate, text: "Never"), style: .base) {
      TranscriptionContext(appName: nil, priorText: nil)
    }
    recorder.speak()
    recording.finish()
    await clock.tick(by: .seconds(5))
    #expect(recording.isSlowConnection)
    #expect(failure == nil)

    await clock.tick(by: .seconds(55) + .milliseconds(1)) { failure != nil }
    #expect(failure == "Transcription timed out. Try again.")
    #expect(!recording.isSlowConnection)
  }

  @Test("preview drop mid-speech clears draft, continues recording, and inserts recovered transcript")
  func previewDropMidSpeechRecoversWholeUtterance() async {
    let rig = KeyboardRecordingTests.Rig()
    rig.model.makeTranscriber = { PreviewDropTranscriber(text: "Half and the rest.") }
    rig.model.tapMic()
    rig.recorder.speak()
    #expect(await until { rig.model.recordingPreview == "Half" })
    rig.recorder.speak()
    #expect(await until { rig.model.recordingPreview.isEmpty })
    #expect(rig.model.voiceState.isRecording)

    rig.model.tapMic()
    #expect(await until { rig.model.isSettled })
    #expect(rig.field.before == "Hello Half and the rest.")
    #expect(rig.inbox.saved?.entry.text == "Half and the rest.")
  }

  @Test("leaving the keyboard during a slow network keeps the upload alive and reports late outcomes")
  func leavingKeyboardDuringSlowNetworkSavesOrReportsSpecificError() async {
    let (gate, release) = AsyncStream.makeStream(of: Void.self)
    let rig = KeyboardRecordingTests.Rig()
    rig.model.makeTranscriber = { SlowTranscriber(gate: gate, text: "Finished in background.") }
    rig.model.tapMic()
    rig.recorder.speak()
    rig.model.tapMic()
    #expect(rig.model.voiceState.phase == .processing)

    rig.model.leave()
    #expect(rig.model.recording == nil)
    release.yield(())
    release.finish()
    #expect(await until { rig.inbox.saved?.entry.text == "Finished in background." })
    #expect(rig.field.before == "Hello")

    let failRig = KeyboardRecordingTests.Rig()
    let (failGate, releaseFail) = AsyncStream.makeStream(of: Void.self)
    failRig.model.makeTranscriber = {
      DelayedFailureTranscriber(gate: failGate, error: URLError(.timedOut))
    }
    failRig.model.tapMic()
    failRig.recorder.speak()
    failRig.model.tapMic()
    failRig.model.leave()
    releaseFail.yield(())
    releaseFail.finish()
    #expect(await until { failRig.model.statusLine == "Connection timed out. Try again." })
  }

  @Test("switching fields while stuck on a slow network saves to Library instead of inserting in wrong field")
  func switchingFieldsDuringSlowProcessingSavesToLibrary() async {
    let (gate, release) = AsyncStream.makeStream(of: Void.self)
    let rig = KeyboardRecordingTests.Rig()
    rig.model.makeTranscriber = { SlowTranscriber(gate: gate, text: "Delayed words.") }
    rig.model.tapMic()
    rig.recorder.speak()
    rig.model.tapMic()
    // User switches text fields while waiting on a slow connection.
    rig.field.documentIdentifier = UUID()
    release.yield(())
    release.finish()
    #expect(await until { rig.model.isSettled })
    #expect(rig.field.before == "Hello")
    #expect(rig.inbox.saved?.entry.text == "Delayed words.")
    #expect(rig.model.statusLine == "Dictation saved to Library")
  }

  @Test("sustained backpressure past 256 buffered frames fails cleanly to protect keyboard memory")
  func sustainedBackpressurePastBufferCapFailsCleanly() {
    let recorder = KeyboardRecordingTests.Recorder()
    var failure: String?
    let recording = KeyboardRecording(recorder: recorder) { outcome in
      if case .failed(let message) = outcome { failure = message }
    }
    let (gate, _) = AsyncStream.makeStream(of: Void.self)
    recording.begin(transcriber: SlowTranscriber(gate: gate, text: "Blocked"), style: .base) {
      TranscriptionContext(appName: nil, priorText: nil)
    }
    let frame = Data(repeating: 1, count: 1_536)
    // Emit synchronously without yielding so the upload task hasn't started
    // draining yet; past 256 frames, backpressure must fail cleanly.
    for _ in 0..<260 where failure == nil {
      recorder.receive?(frame, 0.5)
    }
    #expect(failure == "Connection too slow. Try again.")
  }

  @Test("APIKeySubmission never saves a key when unreachable on terrible networks")
  func apiKeySubmissionNeverSavesWhenUnreachable() async {
    let store = InMemoryAPIKeyStore()
    let submission = APIKeySubmission(keyStore: store) { _ in .unreachable }
    let outcome = await submission.submit("candidate-key")
    #expect(outcome == .unreachable)
    #expect(!store.hasKey)
    #expect(
      outcome.failureReport?.inlineText
        == "Couldn’t reach AssemblyAI. Check your internet connection and try again."
    )
  }
}
