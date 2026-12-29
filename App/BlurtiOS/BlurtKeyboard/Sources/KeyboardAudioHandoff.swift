import AVFoundation  // invariant-ok: non-recording audio session handoff to resume music after WebKit capture
import BlurtEngine
import Foundation
import Synchronization
import os

/// Coordinates `AVAudioSession` around WebKit's `getUserMedia` capture so external
/// audio (music, podcasts) paused during dictation resumes once capture finishes.
///
/// WebKit's `AudioSessionCocoa` deactivates its session with `withOptions:0`
/// (without `.notifyOthersOnDeactivation`), leaving interrupted apps paused.
/// When external audio is playing at dictation start, this handoff claims the
/// interruption with a non-recording `.playback` session before WebKit opens the
/// microphone, then deactivates with `.notifyOthersOnDeactivation` after capture
/// and `setMicrophoneCaptureState(.none)` complete.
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
      try session.setActive(false, options: .notifyOthersOnDeactivation)
    }
  }

  private static let log = HostIdentity.current.logger("KeyboardAudio")

  /// Serial queue so `AVAudioSession` calls stay off the main actor and a rapid
  /// restart never races the previous stop's deactivation.
  private let queue = DispatchQueue(label: HostIdentity.current.queueLabel("KeyboardAudio"), qos: .userInitiated)
  private let control: any SessionControl
  private let ownsInterruption = Mutex<Bool>(false)

  init(control: any SessionControl = SystemSession()) {
    self.control = control
  }

  /// Pauses external audio via this extension's own `.playback` session when
  /// another app is playing, so iOS attributes the interruption to us before
  /// WebKit starts capture. Completes immediately when nothing else is playing.
  func prepareForCapture(completion: @escaping @Sendable () -> Void) {
    queue.async { [self] in
      let alreadyOwns = ownsInterruption.withLock { $0 }
      if !alreadyOwns, control.isOtherAudioPlaying {
        do {
          try control.pauseOtherAudio()
        } catch {
          Self.log.notice("could not pause other audio before capture: \(error.localizedDescription, privacy: .public)")
        }
        ownsInterruption.withLock { $0 = true }
      }
      completion()
    }
  }

  /// Deactivates the audio session with `.notifyOthersOnDeactivation` if external
  /// audio was playing when dictation started, letting interrupted players resume.
  func resumeOtherAudioIfNeeded(completion: (@Sendable () -> Void)? = nil) {
    queue.async { [self] in
      let shouldResume = ownsInterruption.withLock { owned in
        guard owned else {
          return false
        }
        owned = false
        return true
      }
      if shouldResume {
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
}
