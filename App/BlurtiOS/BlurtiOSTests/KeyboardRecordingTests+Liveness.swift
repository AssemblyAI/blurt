import BlurtEngine
import Foundation
import Testing
import UIKit

@testable import BlurtiOSCore

extension KeyboardRecordingTests {
  private struct ScriptedTranscriber: TranscriberProtocol {
    let run: @Sendable (AsyncStream<Data>) async throws -> DictationTranscript
    var onWarmUp: (@Sendable () async -> Void)?

    func transcribe(
      frames: AsyncStream<Data>, sampleRate _: Int, context _: TranscriptionContext?, rewrite _: RewriteMode?
    ) async throws -> DictationTranscript {
      try await run(frames)
    }

    func warmUp() async {
      await onWarmUp?()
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
  private final class OutcomeBox {
    var failure: String?
  }

  @MainActor
  private struct WatchdogRig {
    let recorder = Recorder()
    let clock = WatchdogClock()
    private let outcomes = OutcomeBox()

    var failure: String? { outcomes.failure }

    func start(transcriber: any TranscriberProtocol = StubTranscriber(text: "hi")) -> KeyboardRecording {
      let box = outcomes
      let active = KeyboardRecording(recorder: recorder, now: clock.now, sleep: clock.sleep) { outcome in
        if case .failed(let message) = outcome { box.failure = message }
      }
      active.begin(transcriber: transcriber, style: .base) { KeyboardRecordingTests.emptyContext }
      return active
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
    let rig = Rig()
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

  @Test("a press notices setup undone while the keyboard stayed open")
  func setupUndoneWhileOpen() {
    let rig = Rig()
    #expect(rig.model.voiceState.isReady)
    rig.store.remove(forKey: KeyboardPreferences.key)
    rig.model.tapMic()
    #expect(rig.recorder.receive == nil)
    #expect(!rig.model.voiceState.isReady)
    #expect(rig.model.statusLine == "Open Blurt to finish setup.")
  }

  @Test("a rejected credential disables readiness and asks to reconnect")
  func rejectedCredential() async {
    let rig = Rig()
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
    let rig = Rig()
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
    let tooShort = Rig()
    tooShort.model.tapMic()
    tooShort.recorder.receive?(Data(repeating: 1, count: RecordingLimits.minPCMBytes - 1), 0.5)
    tooShort.model.tapMic()
    #expect(tooShort.model.isSettled)
    #expect(tooShort.model.statusLine == "Too short. Speak a little longer.")

    let exact = Rig()
    exact.model.tapMic()
    exact.recorder.receive?(Data(repeating: 1, count: RecordingLimits.minPCMBytes), 0.5)
    exact.model.tapMic()
    #expect(exact.model.voiceState.phase == .processing)
    #expect(await until { exact.model.isSettled })
    #expect(exact.field.before == "Hello there.")
  }

  @Test("cancelling a recording directly is idempotent and ignores late callbacks")
  func cancelIdempotent() {
    let recorder = Recorder()
    var outcomes: [KeyboardRecording.Outcome] = []
    let recording = KeyboardRecording(recorder: recorder) { outcomes.append($0) }
    recording.begin(transcriber: StubTranscriber(text: "hi"), style: .base) { Self.emptyContext }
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
    let recording = rig.start()
    await rig.clock.tick(by: .seconds(5))
    #expect(recording.phase == .connecting)
    #expect(rig.failure == nil)
    await rig.clock.tick(by: .milliseconds(1)) { rig.failure != nil }
    #expect(rig.failure == KeyboardRecording.unavailableMessage)
  }

  @Test("watchdog finishes a stalled recording only after 2 seconds, keeping what was said")
  func recordingStallTimeout() async {
    let rig = WatchdogRig()
    let recording = rig.start(transcriber: Self.hangingTranscriber())
    rig.recorder.speak()
    await rig.clock.tick(by: .seconds(2))
    #expect(recording.phase == .recording)
    await rig.clock.tick(by: .milliseconds(1)) { recording.phase == .processing }
    #expect(recording.phase == .processing)
    #expect(rig.recorder.stops == 1)
    #expect(rig.failure == nil)
    recording.cancel()
  }

  @Test("watchdog auto-releases at exact keyboard extension maxDurationSeconds")
  func autoRelease() async {
    let rig = WatchdogRig()
    let recording = rig.start(transcriber: Self.hangingTranscriber())
    let bytesPerSecond = RecordingLimits.sampleRate * RecordingLimits.bytesPerSample
    let targetBytes = Int(KeyboardRecording.maxDurationSeconds) * bytesPerSecond
    let chunkSize = 1_000_000
    let chunk = Data(count: chunkSize)
    for _ in 0..<(targetBytes / chunkSize) {
      rig.recorder.receive?(chunk, 0.5)
    }
    rig.recorder.receive?(Data(count: (targetBytes % chunkSize) - 1), 0.5)
    await rig.clock.tick(by: .milliseconds(500))
    #expect(recording.phase == .recording)
    rig.recorder.receive?(Data(count: 1), 0.5)
    await rig.clock.tick(by: .milliseconds(500)) { recording.phase == .processing }
    #expect(recording.phase == .processing)
    #expect(rig.recorder.stops == 1)
    recording.cancel()
  }

  @Test("two minutes of dictation with a long quiet stretch stay open until Finish")
  func twoMinutePreview() async {
    let clock = WatchdogClock()
    let recorder = Recorder()
    var seconds: Double?
    let recording = KeyboardRecording(recorder: recorder, now: clock.now, sleep: clock.sleep) { outcome in
      if case .text(_, let duration) = outcome { seconds = duration }
    }
    recording.begin(transcriber: StubTranscriber(text: "Finished.", draft: "First words"), style: .base) {
      Self.emptyContext
    }
    let size = RecordingLimits.sampleRate * RecordingLimits.bytesPerSample
    let silence = Data(count: size)
    let speech = Data(repeating: 1, count: size)
    for second in 1...120 {
      let quiet = (10...55).contains(second)
      recorder.receive?(quiet ? silence : speech, quiet ? 0 : 0.5)
      clock.instant = clock.instant.advanced(by: .seconds(1))
      if second.isMultiple(of: 10) {
        await clock.tick()
        #expect(recording.phase == .recording)
        #expect(recorder.stops == 0)
      }
    }
    #expect(recording.preview == "First words")
    recording.finish()
    #expect(await until { seconds == 120 })
    #expect(recorder.stops == 1)
  }

  @Test("begin warms the transcriber during connecting and defers context creation until audio arrives")
  func warmUpAndDeferredContext() async {
    let recorder = Recorder()
    var warmed = false
    var contextBuilds = 0
    let transcriber = ScriptedTranscriber(
      run: { frames in
        for await _ in frames {
          // Drain until finished.
        }
        return DictationTranscript(text: "ok")
      },
      onWarmUp: {
        await MainActor.run { warmed = true }
      }
    )
    let recording = KeyboardRecording(recorder: recorder) { _ in
      // Unused outcome in warm-up check.
    }
    recording.begin(transcriber: transcriber, style: .base) {
      contextBuilds += 1
      return Self.emptyContext
    }
    #expect(contextBuilds == 0)
    #expect(await until { warmed })
    recorder.speak()
    #expect(contextBuilds == 1)
    recording.cancel()
  }

  @Test("watchdog times out processing only after 60 seconds")
  func processingTimeout() async {
    let rig = WatchdogRig()
    let recording = rig.start(transcriber: Self.hangingTranscriber())
    rig.recorder.speak()
    recording.finish()
    #expect(recording.phase == .processing)
    await rig.clock.tick(by: .seconds(60))
    #expect(rig.failure == nil)
    await rig.clock.tick(by: .milliseconds(1)) { rig.failure != nil }
    #expect(rig.failure == "Transcription timed out. Try again.")
  }

  @Test("a final transcript arriving while still recording stops capture and delivers the text")
  func earlyFinalTranscriptDelivered() async {
    let recorder = Recorder()
    var delivered: String?
    var failure: String?
    let recording = KeyboardRecording(recorder: recorder) { outcome in
      if case .text(let prepared, _) = outcome {
        delivered = prepared.text
      } else if case .failed(let message) = outcome {
        failure = message
      }
    }
    let transcriber = ScriptedTranscriber { _ in
      DictationTranscript(text: "Early finish.")
    }
    recording.begin(transcriber: transcriber, style: .base) { Self.emptyContext }
    recorder.speak()
    #expect(await until { delivered != nil || failure != nil })
    #expect(failure == nil)
    #expect(delivered == "Early finish.")
    #expect(recorder.stops == 1)
  }
}
