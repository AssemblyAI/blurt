import AssemblyAI
import BlurtEngine
import Foundation
import Testing

@testable import BlurtiOSCore

/// Simulates terrible network conditions in the iPhone keyboard: offline at
/// press time, slow processing escalation, timeouts, connection drops, rate
/// limits, server outages, captive portals, and burst buffering under stalls.
@MainActor
@Suite("Keyboard poor network simulation", .serialized)
struct KeyboardPoorNetworkTests {
  nonisolated struct FailingTranscriber: TranscriberProtocol {
    let error: any Error
    let waitForFinish: Bool

    func transcribe(
      frames: AsyncStream<Data>, sampleRate _: Int, context _: TranscriptionContext?, rewrite _: RewriteMode?
    ) async throws -> DictationTranscript {
      if waitForFinish {
        for await _ in frames {
          // Wait until user taps Finish before throwing.
        }
      }
      throw error
    }

    func warmUp() {
      // No-op stub warm-up.
    }
  }

  nonisolated struct SlowTranscriber: TranscriberProtocol {
    let gate: AsyncStream<Void>
    let text: String

    func transcribe(
      frames: AsyncStream<Data>, sampleRate _: Int, context _: TranscriptionContext?, rewrite _: RewriteMode?
    ) async -> DictationTranscript {
      for await _ in frames {
        // Drain all recorded audio.
      }
      for await _ in gate {
        break
      }
      return DictationTranscript(text: text)
    }

    func warmUp() {
      // No-op stub warm-up.
    }
  }

  func assertFailureMessage(for error: any Error, equals expected: String) async {
    let rig = KeyboardRecordingTests.Rig()
    rig.model.makeTranscriber = { FailingTranscriber(error: error, waitForFinish: true) }
    rig.model.tapMic()
    rig.recorder.speak()
    rig.model.tapMic()
    #expect(await until { rig.model.isSettled })
    #expect(rig.model.statusLine == expected)
    #expect(rig.model.voiceState.isReady)
  }

  @Test(
    "specific terrible-network failures surface actionable keyboard status messages",
    arguments: [
      (URLError(.notConnectedToInternet) as any Error, "No internet connection. Try again."),
      (URLError(.dataNotAllowed) as any Error, "No internet connection. Try again."),
      (URLError(.timedOut) as any Error, "Connection timed out. Try again."),
      (URLError(.networkConnectionLost) as any Error, "Connection lost. Try again."),
      (POSIXError(.ECONNRESET) as any Error, "Connection lost. Try again."),
      (AssemblyAIError.http(status: 429, message: nil) as any Error, "Too many requests. Try again shortly."),
      (AssemblyAIError.http(status: 503, message: nil) as any Error, "Service temporarily unavailable. Try again."),
      (AssemblyAIError.malformedResponse as any Error, "Unexpected response. Check your connection."),
    ]
  )
  func actionableErrorMessages(error: any Error, expected: String) async {
    await assertFailureMessage(for: error, equals: expected)
  }

  @Test("offline failure mid-recording stops capture early and allows immediate retry")
  func offlineFailsFastWhileRecording() async {
    let rig = KeyboardRecordingTests.Rig()
    rig.model.makeTranscriber = {
      FailingTranscriber(error: URLError(.notConnectedToInternet), waitForFinish: false)
    }
    rig.model.tapMic()
    rig.recorder.speak()
    // User never tapped Finish; the offline error stops capture immediately.
    #expect(await until { rig.model.isSettled })
    #expect(rig.recorder.stops == 1)
    #expect(rig.model.statusLine == "No internet connection. Try again.")

    // Once connection returns, tapping the mic recovers cleanly.
    rig.model.makeTranscriber = { StubTranscriber(text: "Back online.") }
    rig.model.tapMic()
    rig.recorder.speak()
    rig.model.tapMic()
    #expect(await until { rig.model.isSettled })
    #expect(rig.field.before == "Hello Back online.")
  }

  @Test("slow processing resets meter level, escalates to Slow connection… at 5 s, and still inserts when done")
  func slowProcessingEscalationAndRecovery() async {
    let clock = KeyboardRecordingTests.WatchdogClock()
    let recorder = KeyboardRecordingTests.Recorder()
    let (gate, release) = AsyncStream.makeStream(of: Void.self)
    var delivered: String?
    let recording = KeyboardRecording(recorder: recorder, now: clock.now, sleep: clock.sleep) { outcome in
      if case .text(let prepared, _) = outcome { delivered = prepared.text }
    }
    recording.begin(transcriber: SlowTranscriber(gate: gate, text: "Arrived late."), style: .base) {
      TranscriptionContext(appName: nil, priorText: nil)
    }
    recorder.speak()
    #expect(recording.level == 0.75)

    recording.finish()
    #expect(recording.phase == .processing)
    #expect(recording.level == 0)
    #expect(!recording.isSlowConnection)
    #expect(
      VoiceState(phase: recording.phase, isReady: true, isSlowConnection: recording.isSlowConnection).activity
        == "Transcribing…"
    )

    await clock.tick(by: .milliseconds(4_900))
    #expect(!recording.isSlowConnection)

    await clock.tick(by: .milliseconds(100))
    #expect(recording.isSlowConnection)
    #expect(
      VoiceState(phase: recording.phase, isReady: true, isSlowConnection: recording.isSlowConnection).activity
        == "Slow connection…"
    )

    release.yield(())
    release.finish()
    #expect(await until { delivered == "Arrived late." })
    #expect(!recording.isSlowConnection)
  }

  @Test("keyboard absorbs a brief burst of > 64 frames before backpressure drops the session")
  func startupBurstHeadroom() async {
    let recorder = KeyboardRecordingTests.Recorder()
    let (releaseRead, allowRead) = AsyncStream.makeStream(of: Void.self)
    var delivered: String?
    var failure: String?
    let transcriber = SlowTranscriber(gate: releaseRead, text: "Buffered burst.")
    let recording = KeyboardRecording(recorder: recorder) { outcome in
      switch outcome {
      case .text(let prepared, _):
        delivered = prepared.text

      case .failed(let message), .silent(let message):
        failure = message

      case .rejected:
        failure = "rejected"
      }
    }
    recording.begin(transcriber: transcriber, style: .base) {
      TranscriptionContext(appName: nil, priorText: nil)
    }
    // Deliver 100 frames (~4.8 s) rapidly without cancelling or failing.
    let frame = Data(repeating: 1, count: 1_536)
    for _ in 0..<100 {
      recorder.receive?(frame, 0.5)
    }
    #expect(failure == nil)
    recording.finish()
    allowRead.yield(())
    allowRead.finish()
    #expect(await until { delivered == "Buffered burst." || failure != nil })
    #expect(failure == nil)
    #expect(delivered == "Buffered burst.")
  }
}
