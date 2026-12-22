import BlurtEngine
import Foundation
import Testing
import UIKit

@testable import BlurtiOSCore

@MainActor
@Suite("Keyboard recording liveness and readiness", .serialized)
struct KeyboardRecordingLivenessTests {
  private struct ScriptedTranscriber: TranscriberProtocol {
    let run: @Sendable (AsyncStream<Data>) async throws -> DictationTranscript

    func transcribe(
      frames: AsyncStream<Data>, sampleRate _: Int, context _: TranscriptionContext?, rewrite _: RewriteMode?
    ) async throws -> DictationTranscript {
      try await run(frames)
    }

    func warmUp() {
      // No connection to pre-open in the scripted test double.
    }
  }

  @MainActor
  private final class WatchdogClock {
    var instant = ContinuousClock.now
    private var wake: AsyncStream<Void>.Continuation?
    private(set) var waits = 0

    func now() -> ContinuousClock.Instant { instant }

    func sleep(_: Duration) async {
      let (stream, continuation) = AsyncStream.makeStream(of: Void.self)
      wake = continuation
      waits += 1
      for await _ in stream {
        break
      }
    }

    func tick(by duration: Duration = .zero, untilDone: () -> Bool = { false }) async {
      instant = instant.advanced(by: duration)
      if waits == 0 {
        #expect(await until(.seconds(2)) { self.waits > 0 })
      }
      let nextWait = waits + 1
      let current = wake
      wake = nil
      current?.yield(())
      current?.finish()
      #expect(await until(.seconds(2)) { self.waits >= nextWait || untilDone() })
    }
  }

  @MainActor
  private final class WatchdogRig {
    let recorder = KeyboardRecordingTests.Recorder()
    let clock = WatchdogClock()
    var failure: String?
    var recording: KeyboardRecording?

    func start(transcriber: any TranscriberProtocol = StubTranscriber(text: "hi")) {
      let active = KeyboardRecording(recorder: recorder, now: clock.now, sleep: clock.sleep) { [weak self] outcome in
        if case .failed(let message) = outcome { self?.failure = message }
      }
      recording = active
      active.begin(transcriber: transcriber, context: KeyboardRecordingLivenessTests.emptyContext, style: .base)
    }
  }

  private static let emptyContext = TranscriptionContext(appName: nil, priorText: nil)

  private static func hangingTranscriber() -> ScriptedTranscriber {
    ScriptedTranscriber { frames in
      for await _ in frames {
        // Drain frames until finish() closes the stream.
      }
      let never = AsyncStream<Void> { _ in
        // Intentionally never yields so cancellation drives exit.
      }
      for await _ in never {
        // Wait for cancellation.
      }
      throw CancellationError()
    }
  }

  @Test("password content types block capture and missing recorder or settings disable readiness")
  func passwordAndReadiness() {
    let rig = KeyboardRecordingTests.Rig()
    for contentType in [UITextContentType.password, .newPassword] {
      rig.field.textContentType = contentType
      #expect(rig.field.isPasswordField)
      rig.model.tapMic()
      #expect(rig.recorder.receive == nil)
    }
    rig.field.textContentType = .username
    #expect(!rig.field.isPasswordField)
    rig.field.textContentType = nil

    rig.model.makeRecorder = nil
    rig.model.appeared()
    #expect(!rig.model.voiceState.isReady)
    #expect(rig.model.statusLine == "Open Blurt to finish setup.")

    rig.model.makeRecorder = { rig.recorder }
    rig.store.remove(forKey: KeyboardPreferences.key)
    rig.model.appeared()
    #expect(!rig.model.voiceState.isReady)
    #expect(rig.model.statusLine == "Open Blurt to finish setup.")
  }

  @Test("a rejected credential disables readiness and asks to reconnect")
  func rejectedCredential() async {
    let rig = KeyboardRecordingTests.Rig()
    rig.model.makeTranscriber = {
      ScriptedTranscriber { _ in throw TranscriberError.credentialRejected(nil) }
    }
    rig.model.tapMic()
    rig.recorder.speak()
    rig.model.tapMic()
    #expect(await until { rig.model.isSettled })
    #expect(!rig.model.voiceState.isReady)
    #expect(rig.model.statusLine == "Open Blurt to reconnect.")
  }

  @Test("an unsaved dictation still inserts and reports that it was not saved")
  func unsavedDictation() async {
    let rig = KeyboardRecordingTests.Rig()
    rig.model.saveKeyboardResult = nil
    rig.model.tapMic()
    rig.recorder.speak()
    rig.model.tapMic()
    let settled = await until { rig.model.isSettled }
    #expect(settled)
    #expect(rig.model.statusLine == "Inserted but not saved to Library")
    #expect(rig.field.before == "Hello there.")
  }

  @Test("finishing accepts exactly the minimum PCM byte count and rejects one byte less")
  func minimumAudioLength() async {
    let tooShort = KeyboardRecordingTests.Rig()
    tooShort.model.tapMic()
    tooShort.recorder.receive?(Data(repeating: 1, count: RecordingLimits.minPCMBytes - 1), 0.5)
    tooShort.model.tapMic()
    #expect(tooShort.model.isSettled)
    #expect(tooShort.model.statusLine == "Too short. Speak a little longer.")

    let exact = KeyboardRecordingTests.Rig()
    exact.model.tapMic()
    exact.recorder.receive?(Data(repeating: 1, count: RecordingLimits.minPCMBytes), 0.5)
    exact.model.tapMic()
    #expect(exact.model.voiceState.phase == .processing)
    #expect(await until { exact.model.isSettled })
    #expect(exact.field.before == "Hello there.")
  }

  @Test("cancelling a recording directly is idempotent and ignores late callbacks")
  func cancelIdempotent() {
    let recorder = KeyboardRecordingTests.Recorder()
    var outcomes: [KeyboardRecording.Outcome] = []
    let recording = KeyboardRecording(recorder: recorder) { outcomes.append($0) }
    recording.begin(transcriber: StubTranscriber(text: "hi"), context: Self.emptyContext, style: .base)
    recording.cancel()
    recording.cancel()
    recorder.speak()
    recorder.failure?()
    #expect(recorder.stops == 1)
    #expect(outcomes.isEmpty)
  }

  @Test("watchdog fails connecting only after 5 seconds")
  func connectingTimeout() async {
    let rig = WatchdogRig()
    rig.start()
    await rig.clock.tick(by: .seconds(5))
    #expect(rig.recording?.phase == .connecting)
    #expect(rig.failure == nil)
    await rig.clock.tick(by: .milliseconds(1)) { rig.failure != nil }
    #expect(rig.failure == KeyboardRecording.unavailableMessage)
  }

  @Test("watchdog fails stalled recording only after 2 seconds")
  func recordingStallTimeout() async {
    let rig = WatchdogRig()
    rig.start()
    rig.recorder.speak()
    await rig.clock.tick(by: .seconds(2))
    #expect(rig.recording?.phase == .recording)
    #expect(rig.failure == nil)
    await rig.clock.tick(by: .milliseconds(1)) { rig.failure != nil }
    #expect(rig.failure == "Recording stopped. Try again.")
  }

  @Test("watchdog auto-releases at exact autoReleaseSeconds")
  func autoRelease() async {
    let rig = WatchdogRig()
    rig.start(transcriber: Self.hangingTranscriber())
    let bytesPerSecond = RecordingLimits.sampleRate * RecordingLimits.bytesPerSample
    let targetBytes = Int(RecordingLimits.autoReleaseSeconds) * bytesPerSecond
    let chunkSize = 1_000_000
    let chunk = Data(count: chunkSize)
    for _ in 0..<(targetBytes / chunkSize) {
      rig.recorder.receive?(chunk, 0.5)
    }
    rig.recorder.receive?(Data(count: (targetBytes % chunkSize) - 1), 0.5)
    await rig.clock.tick(by: .milliseconds(500))
    #expect(rig.recording?.phase == .recording)
    rig.recorder.receive?(Data(count: 1), 0.5)
    await rig.clock.tick(by: .milliseconds(500)) { rig.recording?.phase == .processing }
    #expect(rig.recording?.phase == .processing)
    #expect(rig.recorder.stops == 1)
    rig.recording?.cancel()
  }

  @Test("watchdog times out processing only after 60 seconds")
  func processingTimeout() async {
    let rig = WatchdogRig()
    rig.start(transcriber: Self.hangingTranscriber())
    rig.recorder.speak()
    rig.recording?.finish()
    #expect(rig.recording?.phase == .processing)
    await rig.clock.tick(by: .seconds(60))
    #expect(rig.failure == nil)
    await rig.clock.tick(by: .milliseconds(1)) { rig.failure != nil }
    #expect(rig.failure == "Transcription timed out. Try again.")
  }
}
