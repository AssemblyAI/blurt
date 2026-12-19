import AVFoundation
import BlurtEngine
import Foundation
import Observation

#if canImport(NowPlaying)
  import NowPlaying
#endif

/// Plays one saved clip at a time. A pause from system controls retains the
/// player and position. Stop, deletion or a new clip ends the session.
@Observable
final class ClipPlayer: NSObject, AVAudioPlayerDelegate, ClipPlaying {
  private(set) var playingID: UUID?
  private(set) var pausedID: UUID?
  @ObservationIgnored private var player: AVAudioPlayer?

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
    guard let audio = try? AVAudioPlayer(contentsOf: url) else {
      return
    }
    audio.delegate = self
    guard audio.play() else {
      return
    }
    player = audio
    playingID = id
    #if canImport(NowPlaying)
      if #available(macOS 27, *) {
        let controls = ClipControls(owner: self, duration: audio.duration)
        endSession = { controls.end() }
      }
    #endif
  }

  private func resume() {
    guard let pausedID else {
      return
    }
    guard player?.play() == true else {
      stop()
      return
    }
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

  nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully _: Bool) {
    finished(ObjectIdentifier(player))
  }

  nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error _: (any Error)?) {
    finished(ObjectIdentifier(player))
  }

  nonisolated private func finished(_ identity: ObjectIdentifier) {
    Task { @MainActor [weak self] in
      guard let self, let player, ObjectIdentifier(player) == identity else {
        return
      }
      stop()
    }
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
