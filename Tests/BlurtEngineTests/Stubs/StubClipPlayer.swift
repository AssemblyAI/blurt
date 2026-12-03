import Foundation

@testable import BlurtEngine

/// The Library's player with no audio: remembers which entry it would be
/// playing.
@MainActor
final class StubClipPlayer: ClipPlaying {
  private(set) var playingID: UUID?
  private(set) var played: [URL] = []

  func toggle(_ url: URL, id: UUID) {
    if playingID == id {
      stop()
      return
    }
    played.append(url)
    playingID = id
  }

  func stop() { playingID = nil }
}
