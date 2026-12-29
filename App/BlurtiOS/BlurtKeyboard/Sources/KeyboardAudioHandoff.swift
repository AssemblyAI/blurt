import AVFoundation  // invariant-ok: non-recording audio session handoff to resume music after WebKit capture
import BlurtEngine
import Foundation
import Synchronization
import os

/// Coordinates `AVAudioSession` around WebKit's `getUserMedia` capture so external
/// audio (music, podcasts) paused during dictation resumes once capture finishes.
///
/// WebKit's `AudioSessionCocoa` runs in the GPU process, interrupts this
/// extension's `.playback` session when capture begins, and deactivates its own
/// `.playAndRecord` session asynchronously with `withOptions:0` (without
/// `.notifyOthersOnDeactivation`), leaving interrupted apps paused.
/// When external audio is playing at dictation start, this handoff claims the
/// interruption with a non-recording `.playback` session before WebKit opens the
/// microphone. Once capture and `setMicrophoneCaptureState(.none)` complete, it
/// waits briefly for WebKit's async deactivation to settle, then re-activates
/// `.playback` and immediately deactivates with `.notifyOthersOnDeactivation` so
/// `audiomxd` transitions an active session to inactive and sends `.shouldResume`.
nonisolated final class KeyboardAudioHandoff: Sendable {
  protocol SessionControl: Sendable {
    var isOtherAudioPlaying: Bool { get }

    func pauseOtherAudio() throws
    func notifyOthersOnDeactivation() throws
  }

  struct SystemSession: SessionControl {
    var isOtherAudioPlaying: Bool {
      AVAudioSession.sharedInstance().isOtherAudioPlaying  // invariant-ok: playback state check only
    }

    func pauseOtherAudio() throws {
      let session = AVAudioSession.sharedInstance()  // invariant-ok: non-recording .playback handoff
      try session.setCategory(.playback, mode: .default, options: [])
      try session.setActive(true)
    }

    func notifyOthersOnDeactivation() throws {
      let session = AVAudioSession.sharedInstance()  // invariant-ok: notify music players on deactivation
      // WebKit's GPU process interrupts this extension's session during capture
      // and deactivates with options:0; calling setActive(false) on an already-
      // inactive session is a no-op in audiomxd, so briefly re-claim `.playback`
      // before deactivating with `.notifyOthersOnDeactivation`.
      try session.setCategory(.playback, mode: .default, options: [])
      try session.setActive(true)
      try session.setActive(false, options: .notifyOthersOnDeactivation)
    }
  }

  private struct State {
    var ownsInterruption = false
    var generation: UInt64 = 0
  }

  private static let log = HostIdentity.current.logger("KeyboardAudio")

  /// Serial queue so `AVAudioSession` calls stay off the main actor and a rapid
  /// restart never races the previous stop's deactivation.
  private let queue = DispatchQueue(label: HostIdentity.current.queueLabel("KeyboardAudio"), qos: .userInitiated)
  private let control: any SessionControl
  private let resumeSettleDelay: DispatchTimeInterval
  private let state = Mutex<State>(State())

  init(
    control: any SessionControl = SystemSession(),
    resumeSettleDelay: DispatchTimeInterval = .milliseconds(250)
  ) {
    self.control = control
    self.resumeSettleDelay = resumeSettleDelay
  }

  /// Pauses external audio via this extension's own `.playback` session when
  /// another app is playing, so iOS attributes the interruption to us before
  /// WebKit starts capture. Completes immediately when nothing else is playing.
  func prepareForCapture(completion: @escaping @Sendable () -> Void) {
    queue.async { [self] in
      let alreadyOwns = state.withLock { current -> Bool in
        current.generation &+= 1
        return current.ownsInterruption
      }
      if !alreadyOwns, control.isOtherAudioPlaying {
        do {
          try control.pauseOtherAudio()
        } catch {
          Self.log.notice("could not pause other audio before capture: \(error.localizedDescription, privacy: .public)")
        }
        state.withLock { $0.ownsInterruption = true }
      }
      completion()
    }
  }

  /// Deactivates the audio session with `.notifyOthersOnDeactivation` if external
  /// audio was playing when dictation started, letting interrupted players resume.
  /// Waits `resumeSettleDelay` so WebKit's async GPU-process `setActive:NO` lands
  /// first; a rapid new capture cancels the pending resume while retaining
  /// interruption ownership.
  func resumeOtherAudioIfNeeded(completion: (@Sendable () -> Void)? = nil) {
    queue.async { [self] in
      let scheduledGeneration: UInt64? = state.withLock { current in
        guard current.ownsInterruption else {
          return nil
        }
        current.generation &+= 1
        return current.generation
      }
      guard let targetGeneration = scheduledGeneration else {
        completion?()
        return
      }
      let finish: @Sendable () -> Void = { [self] in
        completeResume(for: targetGeneration, completion: completion)
      }
      if resumeSettleDelay == .never || resumeSettleDelay == .milliseconds(0) || resumeSettleDelay == .seconds(0) {
        finish()
      } else {
        queue.asyncAfter(deadline: .now() + resumeSettleDelay, execute: finish)
      }
    }
  }

  private func completeResume(for targetGeneration: UInt64, completion: (@Sendable () -> Void)?) {
    let shouldNotify = state.withLock { current -> Bool in
      guard current.ownsInterruption, current.generation == targetGeneration else {
        return false
      }
      current.ownsInterruption = false
      return true
    }
    if shouldNotify, !control.isOtherAudioPlaying {
      do {
        try control.notifyOthersOnDeactivation()
      } catch {
        Self.log.notice(
          "could not notify other audio on deactivation: \(error.localizedDescription, privacy: .public)"
        )
      }
    }
    completion?()
  }
}
