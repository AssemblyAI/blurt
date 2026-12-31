import BlurtEngine
import Foundation
import Observation

/// A single press, its microphone and exactly one streamed upload. No audio
/// is retained here. Only the SDK owns the fallback buffer.
@MainActor
@Observable
package final class KeyboardRecording {
  enum Outcome {
    case text(PreparedDictation, seconds: Double)
    case failed(String)
    /// Finished with nothing in it to transcribe.
    case silent(String)
    case rejected
  }

  static let unavailableMessage = "Microphone unavailable. Try again."

  /// Shorter duration cap for the iOS keyboard extension: 3 minutes of 16 kHz
  /// mono S16LE PCM (~5.76 MiB, ~11.5 MiB peak on buffered fallback) fits safely
  /// inside iOS's ~48–65 MiB extension Jetsam limit alongside Core ML and SwiftUI.
  package static let maxDurationSeconds: Double = 180
  /// How long `.processing` may wait on a poor connection before updating its
  /// label so the keyboard feels responsive rather than frozen.
  static let slowProcessingThreshold: Duration = .seconds(5)

  let document: UUID?
  private(set) var phase: VoiceState.Phase = .connecting
  private(set) var since: Date?
  private(set) var level: Float = 0
  private(set) var preview = ""
  private(set) var isSlowConnection = false
  @ObservationIgnored private var count = 0
  @ObservationIgnored private var lastFrame: ContinuousClock.Instant
  @ObservationIgnored private var upload: Task<Void, Never>?
  @ObservationIgnored private var warmUp: Task<Void, Never>?
  @ObservationIgnored private var watchdog: Task<Void, Never>?
  @ObservationIgnored private let stream = AsyncStream.makeStream(of: Data.self, bufferingPolicy: .bufferingOldest(256))
  @ObservationIgnored private let recorder: any KeyboardRecorder
  @ObservationIgnored private let now: () -> ContinuousClock.Instant
  @ObservationIgnored private let sleep: @MainActor (Duration) async throws -> Void
  @ObservationIgnored private var completed: (Outcome) -> Void
  /// Keeps this recording alive once its model has let it go, until it ends.
  @ObservationIgnored private var leftRecording: KeyboardRecording?
  @ObservationIgnored private var processHold: ProcessHold?
  @ObservationIgnored private var done = false
  @ObservationIgnored private var previewHidden = false
  /// The microphone went before the user finished, as a lock can make it do
  /// ahead of telling the keyboard.
  @ObservationIgnored private(set) var lostMicrophone = false
  /// Spoken before the lock, for a resumed dictation: the timer carries on from there.
  private let earlierDuration: Double

  var duration: Double {
    Double(count) / Double(RecordingLimits.sampleRate * RecordingLimits.bytesPerSample)
  }

  init(
    recorder: any KeyboardRecorder,
    document: UUID? = nil,
    earlierDuration: Double = 0,
    now: @escaping () -> ContinuousClock.Instant = { .now },
    sleep: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
    completed: @escaping (Outcome) -> Void
  ) {
    self.recorder = recorder
    self.document = document
    self.earlierDuration = earlierDuration
    self.now = now
    self.sleep = sleep
    self.completed = completed
    lastFrame = now()
  }

  func begin(
    transcriber: any TranscriberProtocol,
    style: PressStyle,
    context prepareContext: @escaping @MainActor () -> TranscriptionContext
  ) {
    recorder.start { [weak self] frame, level in
      guard let self, !done, phase != .processing else {
        return
      }
      if phase == .connecting {
        since = Date(timeIntervalSinceNow: -earlierDuration)
        setPhase(.recording)
        startUpload(transcriber, context: prepareContext(), style: style)
      }
      lastFrame = now()
      count += frame.count
      self.level = Float(level)
      if case .dropped = stream.continuation.yield(frame) {
        end(.failed("Connection too slow. Try again."))
      }
    } failed: { [weak self] in
      self?.lostInput()
    }
    warmUp = Task.detached { await transcriber.warmUp() }
    let wait = self.sleep
    watchdog = Task { [weak self] in
      while !Task.isCancelled {
        try? await wait(.milliseconds(500))
        guard !Task.isCancelled, let self else {
          return
        }
        checkLiveness()
      }
    }
  }

  private func checkLiveness() {
    let elapsed = lastFrame.duration(to: now())
    if phase == .processing {
      if elapsed > .seconds(60) {
        end(.failed("Transcription timed out. Try again."))
      } else if elapsed >= Self.slowProcessingThreshold, !isSlowConnection {
        isSlowConnection = true
      }
    } else if elapsed > .seconds(phase == .connecting ? 5 : 2) {
      lostInput()
    } else if duration >= Self.maxDurationSeconds {
      finish()
    }
  }

  private func lostInput() {
    guard !done, phase != .processing else {
      return
    }
    // What was said before the microphone went is still worth transcribing.
    if count >= RecordingLimits.minPCMBytes {
      lostMicrophone = true
      finish()
      return
    }
    end(.failed(count == 0 ? Self.unavailableMessage : "Recording stopped. Try again."))
  }

  private func startUpload(_ transcriber: any TranscriberProtocol, context: TranscriptionContext, style: PressStyle) {
    upload = Task { [weak self, frames = stream.stream] in
      do {
        try Task.checkCancellation()
        let result = try await transcriber.transcribe(
          frames: frames, sampleRate: RecordingLimits.sampleRate, context: context, rewrite: style.rewrite
        ) { [weak self] text in
          await self?.showPreview(text)
        }
        guard let self, !done else {
          return
        }
        guard phase == .processing || phase == .recording,
          let text = PreparedDictation(result.text, shortcuts: context.textShortcuts)
        else {
          end(.silent("No speech detected. Try again."))
          return
        }
        end(.text(text, seconds: duration))
      } catch TranscriberError.credentialRejected {
        self?.end(.rejected)
      } catch {
        self?.end(.failed(NetworkFailure.classify(error)?.keyboardMessage ?? "Couldn’t transcribe. Try again."))
      }
    }
  }

  private func showPreview(_ text: String) {
    guard !done, !previewHidden, phase == .recording || text.isEmpty else {
      return
    }
    preview = text
  }

  func hidePreview() {
    previewHidden = true
    preview = ""
  }

  func finish() {
    guard !done, phase != .processing else {
      return
    }
    guard count >= RecordingLimits.minPCMBytes else {
      end(.silent("Too short. Speak a little longer."))
      return
    }
    setPhase(.processing)
    level = 0
    isSlowConnection = false
    lastFrame = now()
    recorder.stop()
    stream.continuation.finish()
  }

  /// The keyboard is going away (screen lock, app switch, or dismissal).
  /// A dictation already processing — or actively recording with enough audio —
  /// finishes transcribing under a background hold and answers `completedAfterLeaving`
  /// instead of being aborted.
  func leave(completing completedAfterLeaving: @escaping (Outcome) -> Void) -> Bool {
    guard !done else {
      return false
    }
    if phase == .recording {
      guard count >= RecordingLimits.minPCMBytes else {
        return false
      }
      finish()
    }
    guard phase == .processing else {
      return false
    }
    completed = completedAfterLeaving
    leftRecording = self
    processHold = ProcessHold(reason: "Finish dictation")
    return true
  }

  private func setPhase(_ next: VoiceState.Phase) {
    phase = next
  }

  func cancel() {
    guard !done else {
      return
    }
    done = true
    preview = ""
    isSlowConnection = false
    watchdog?.cancel()
    warmUp?.cancel()
    upload?.cancel()
    stream.continuation.finish()
    if phase != .processing { recorder.stop() }
    processHold?.release()
    processHold = nil
    leftRecording = nil
  }

  private func end(_ outcome: Outcome) {
    guard !done else {
      return
    }
    cancel()
    completed(outcome)
  }
}
