import BlurtEngine
import Foundation
import Observation

/// A single press, its microphone and exactly one streamed upload. No audio
/// is retained here. Only the SDK owns the over-cap fallback buffer.
@MainActor
@Observable
package final class KeyboardRecording {
  enum Outcome {
    case text(String, seconds: Double)
    case failed(String)
    case rejected
  }

  static let unavailableMessage = "Microphone unavailable. Try again."

  private(set) var phase: PhaseSnapshot.State = .connecting
  private(set) var since: Date?
  private(set) var level: Float = 0
  @ObservationIgnored private var count = 0
  @ObservationIgnored private var lastFrame = ContinuousClock.now
  @ObservationIgnored private var upload: Task<Void, Never>?
  @ObservationIgnored private var watchdog: Task<Void, Never>?
  @ObservationIgnored private let stream = AsyncStream.makeStream(of: Data.self, bufferingPolicy: .bufferingOldest(64))
  @ObservationIgnored private let recorder: any KeyboardRecorder
  @ObservationIgnored private let completed: (Outcome) -> Void
  @ObservationIgnored private var done = false

  private var duration: Double {
    Double(count) / Double(RecordingLimits.sampleRate * RecordingLimits.bytesPerSample)
  }

  init(recorder: any KeyboardRecorder, completed: @escaping (Outcome) -> Void) {
    self.recorder = recorder
    self.completed = completed
  }

  func begin(transcriber: any TranscriberProtocol, context: TranscriptionContext, style: PressStyle) {
    watchdog = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(500))
        guard !Task.isCancelled, let self else {
          return
        }
        checkLiveness()
      }
    }
    recorder.start { [weak self] frame, level in
      guard let self, !done, phase != .processing else {
        return
      }
      if phase == .connecting {
        since = Date()
        phase = .recording
        startUpload(transcriber, context: context, style: style)
      }
      lastFrame = .now
      count += frame.count
      self.level = Float(level)
      if case .dropped = stream.continuation.yield(frame) {
        end(.failed("Connection too slow. Try again."))
      }
    } failed: { [weak self] in
      self?.lostInput()
    }
  }

  private func checkLiveness() {
    let elapsed = lastFrame.duration(to: .now)
    if phase == .processing {
      if elapsed > .seconds(60) { end(.failed("Transcription timed out. Try again.")) }
    } else if elapsed > .seconds(phase == .connecting ? 5 : 2) {
      lostInput()
    } else if duration >= RecordingLimits.autoReleaseSeconds {
      finish()
    }
  }

  private func lostInput() {
    guard !done, phase != .processing else {
      return
    }
    end(.failed(count == 0 ? Self.unavailableMessage : "Microphone interrupted. Try again."))
  }

  private func startUpload(_ transcriber: any TranscriberProtocol, context: TranscriptionContext, style: PressStyle) {
    upload = Task { [weak self, frames = stream.stream] in
      do {
        try Task.checkCancellation()
        let result = try await transcriber.transcribe(
          frames: frames, sampleRate: RecordingLimits.sampleRate, context: context, rewrite: style.rewrite
        )
        guard let self, !done else {
          return
        }
        let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard phase == .processing, !text.isEmpty else {
          end(.failed("No speech detected. Try again."))
          return
        }
        end(.text(text, seconds: duration))
      } catch TranscriberError.credentialRejected {
        self?.end(.rejected)
      } catch {
        self?.end(.failed("Couldn’t transcribe. Try again."))
      }
    }
  }

  func finish() {
    guard !done, phase != .processing else {
      return
    }
    guard count >= RecordingLimits.minPCMBytes else {
      end(.failed("Recording too short. Try again."))
      return
    }
    phase = .processing
    lastFrame = .now
    recorder.stop()
    stream.continuation.finish()
  }

  func cancel() {
    guard !done else {
      return
    }
    done = true
    watchdog?.cancel()
    upload?.cancel()
    stream.continuation.finish()
    if phase != .processing { recorder.stop() }
  }

  private func end(_ outcome: Outcome) {
    guard !done else {
      return
    }
    cancel()
    completed(outcome)
  }
}
