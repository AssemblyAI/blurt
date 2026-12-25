import AVFoundation
import AppKit
import BlurtEngine
import Foundation
import Observation
import Synchronization

#if canImport(NowPlaying)
  import NowPlaying
#endif

/// Plays one saved clip at a time. A pause from system controls retains the
/// player and position. Stop, deletion or a new clip ends the session.
@Observable
final class ClipPlayer: ClipPlaying {
  /// File opening, playback and even the final release can block on Core Audio.
  /// Serialize them across clips so the UI can always stop or replace a play.
  nonisolated private final class ClipAudio: NSObject, AVAudioPlayerDelegate, Sendable {
    private static let queue = DispatchQueue(label: HostIdentity.current.queueLabel("ClipAudio"), qos: .userInitiated)
    private let player = Mutex<AVAudioPlayer?>(nil)
    private let cancelled = Mutex(false)
    private let report: @MainActor @Sendable (ClipAudio, TimeInterval?) -> Void

    #if canImport(NowPlaying)
      var currentTime: TimeInterval {
        player.withLockIfAvailable { $0?.currentTime ?? 0 } ?? 0
      }
    #endif

    init(report: @escaping @MainActor @Sendable (ClipAudio, TimeInterval?) -> Void) {
      self.report = report
    }

    func play(_ url: URL) {
      Self.queue.async { [self] in
        guard !cancelled.withLock({ $0 }) else {
          return
        }
        let duration = player.withLock { slot -> TimeInterval? in
          guard !cancelled.withLock({ $0 }),
            let audio = try? AVAudioPlayer(contentsOf: url),
            !cancelled.withLock({ $0 })
          else {
            slot = nil
            return nil
          }
          audio.delegate = self
          guard audio.play() else {
            slot = nil
            return nil
          }
          slot = audio
          return audio.duration
        }
        Task { @MainActor in report(self, duration) }
      }
    }

    func resume() {
      Self.queue.async { [self] in
        if !cancelled.withLock({ $0 }), player.withLock({ $0?.play() }) != true {
          finished()
        }
      }
    }

    #if canImport(NowPlaying)
      func pause() {
        Self.queue.async { [self] in player.withLock { $0?.pause() } }
      }
    #endif

    func stop() {
      cancelled.withLock { $0 = true }
      Self.queue.async { [self] in
        player.withLock { slot in
          slot?.stop()
          slot = nil
        }
      }
    }

    func audioPlayerDidFinishPlaying(_: AVAudioPlayer, successfully _: Bool) { finished() }

    func audioPlayerDecodeErrorDidOccur(_: AVAudioPlayer, error _: (any Error)?) { finished() }

    private func finished() {
      Task { @MainActor in report(self, nil) }
    }
  }

  private(set) var playingID: UUID?
  private(set) var pausedID: UUID?
  @ObservationIgnored private var player: ClipAudio?

  #if canImport(NowPlaying)
    @ObservationIgnored private var endSession: (() -> Void)?
  #endif

  func toggle(_ url: URL, id: UUID) {
    if playingID == id {
      stop()
      return
    }
    if pausedID == id {
      resume()
      return
    }
    stop()
    guard FileManager.default.fileExists(atPath: url.path) else {
      NSSound.beep()
      return
    }
    let audio = ClipAudio { [weak self] source, duration in
      // Even a replay of the same entry has a different player.
      guard let self, player === source else {
        return
      }
      if let duration {
        started(duration: duration)
      } else {
        stop()
      }
    }
    player = audio
    playingID = id
    audio.play(url)
  }

  private func started(duration: TimeInterval) {
    #if canImport(NowPlaying)
      if #available(macOS 27, *) {
        let controls = ClipControls(owner: self, duration: duration)
        endSession = { controls.end() }
      }
    #endif
  }

  private func resume() {
    if playingID != nil {
      return
    }
    guard let pausedID, let player else {
      stop()
      return
    }
    player.resume()
    playingID = pausedID
    self.pausedID = nil
  }

  func stop() {
    #if canImport(NowPlaying)
      endSession?()
      endSession = nil
    #endif
    player?.stop()
    player = nil
    playingID = nil
    pausedID = nil
  }
}

#if canImport(NowPlaying)
  @available(macOS 27, *)
  extension ClipPlayer {
    /// A new model for each play. Dropping its owner on stop makes late
    /// commands harmless, even when the next play is of the same file.
    @Observable
    final class ClipControls: MediaSessionRepresentable {
      nonisolated let id = UUID().uuidString
      let content: (any MediaContentRepresentable)?
      private weak var owner: ClipPlayer?
      @ObservationIgnored private var session: MediaSession<ClipControls>?

      var playbackSnapshot: MediaPlaybackSnapshot? {
        guard let owner, let audio = owner.player else {
          return nil
        }
        return MediaPlaybackSnapshot(
          state: owner.playingID == nil ? .paused : .playing(), elapsedTime: audio.currentTime, timestamp: .now
        )
      }

      var commands: [MediaCommand] {
        [
          .play { [weak self] in self?.owner?.resume() },
          .pause { [weak self] in self?.owner?.pause() },
          .togglePlayPause { [weak self] in
            guard let target = self?.owner else {
              return
            }
            if target.playingID == nil {
              target.resume()
            } else {
              target.pause()
            }
          },
          .stop { [weak self] in self?.owner?.stop() },
        ]
      }

      init(owner: ClipPlayer, duration: TimeInterval) {
        self.owner = owner
        // Neither the Library ID, filename nor transcript leaves the app.
        content = GenericContent(
          id: id, title: "Blurt recording", type: .audio, duration: .finite(duration), artwork: nil
        )
        let publication = MediaSession(self)
        session = publication
        Task { [weak publication] in
          try? await publication?.requestToBecomeApplicationPrimary()
        }
      }

      func end() {
        owner = nil
        session = nil
      }
    }

    private func pause() {
      guard let playingID else {
        return
      }
      player?.pause()
      pausedID = playingID
      self.playingID = nil
    }
  }
#endif
