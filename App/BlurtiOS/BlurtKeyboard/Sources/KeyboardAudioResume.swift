import AVFoundation  // invariant-ok: post-WebKit playback deactivation to resume interrupted music
import BlurtEngine
import Foundation
import Synchronization
import os

/// Resumes external audio (music, podcasts) after WebKit's `getUserMedia` capture
/// finishes and deactivates its GPU-process `AVAudioSession`.
///
/// WebKit's `AudioSessionIOS` deactivates with `withOptions:0` (without
/// `.notifyOthersOnDeactivation`), leaving previously playing apps paused.
/// Rather than claiming `.playback` ahead of capture (which adds startup latency
/// and double-interrupts playing audio), this coordinator only observes whether
/// external audio was playing when dictation began. Once `KeyboardCapturePage`
/// resets `navigator.audioSession.type` to `"auto"` before `AudioContext.close()`
/// and `setMicrophoneCaptureState(.none)` completes, it waits briefly for WebKit's
/// GPU-process deactivation to land in `audiomxd`, then pulses `.playback` active
/// and inactive with `.notifyOthersOnDeactivation` so interrupted players receive
/// `.shouldResume`.
nonisolated final class KeyboardAudioResume: Sendable {
  protocol SessionControl: Sendable {
    var isOtherAudioPlaying: Bool { get }

    func notifyOthersToResume() throws
  }

  struct SystemSession: SessionControl {
    var isOtherAudioPlaying: Bool {
      AVAudioSession.sharedInstance().isOtherAudioPlaying  // invariant-ok: playback state check only
    }

    func notifyOthersToResume() throws {
      let session = AVAudioSession.sharedInstance()  // invariant-ok: notify music players on deactivation
      try session.setCategory(.playback, mode: .default, options: [])
      do {
        try session.setActive(true)
      } catch {
        // Still attempt the deactivation notice if activation was refused.
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        throw error
      }
      try session.setActive(false, options: .notifyOthersOnDeactivation)
    }
  }

  private struct State {
    var shouldResume = false
    var generation: UInt64 = 0
  }

  private static let log = HostIdentity.current.logger("KeyboardAudio")

  /// Serial queue keeping `AVAudioSession` calls off the main actor and
  /// preserving FIFO ordering between rapid stop/restart transitions.
  private let queue = DispatchQueue(label: HostIdentity.current.queueLabel("KeyboardAudio"), qos: .userInitiated)
  private let control: any SessionControl
  private let settleDelay: DispatchTimeInterval
  private let state = Mutex<State>(State())

  init(
    control: any SessionControl = SystemSession(),
    settleDelay: DispatchTimeInterval = .milliseconds(150)
  ) {
    self.control = control
    self.settleDelay = settleDelay
  }

  /// Observes whether external audio is playing before WebKit opens the
  /// microphone, without activating an audio session or interrupting playback.
  /// Cancels any pending delayed resume from a prior dictation while preserving
  /// resume ownership across rapid back-to-back presses.
  func noteCaptureWillBegin(completion: @escaping @Sendable () -> Void) {
    queue.async { [self] in
      let alreadyPending = state.withLock { current -> Bool in
        current.generation &+= 1
        return current.shouldResume
      }
      if !alreadyPending, control.isOtherAudioPlaying {
        state.withLock { $0.shouldResume = true }
      }
      completion()
    }
  }

  /// Schedules a `.notifyOthersOnDeactivation` hand-back if external audio was
  /// playing when dictation started. Waits `settleDelay` so WebKit's GPU-process
  /// `AudioSession::tryToSetActive(false)` completes first; a rapid new capture
  /// cancels this pending resume while retaining `shouldResume`.
  func captureDidEnd(completion: (@Sendable () -> Void)? = nil) {
    queue.async { [self] in
      let scheduledGeneration: UInt64? = state.withLock { current in
        guard current.shouldResume else {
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
      if settleDelay == .never || settleDelay == .milliseconds(0) || settleDelay == .seconds(0) {
        finish()
      } else {
        queue.asyncAfter(deadline: .now() + settleDelay, execute: finish)
      }
    }
  }

  private func completeResume(for targetGeneration: UInt64, completion: (@Sendable () -> Void)?) {
    let shouldNotify = state.withLock { current -> Bool in
      guard current.shouldResume, current.generation == targetGeneration else {
        return false
      }
      current.shouldResume = false
      return true
    }
    if shouldNotify, !control.isOtherAudioPlaying {
      do {
        try control.notifyOthersToResume()
      } catch {
        Self.log.notice(
          "could not notify other audio on deactivation: \(error.localizedDescription, privacy: .public)"
        )
      }
    }
    completion?()
  }
}
