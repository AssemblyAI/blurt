public import Foundation

/// The Library's player seam: one saved clip at a time, and which entry it
/// belongs to (`TranscriptsModel.player`). The Mac app's `ClipPlayer` plays
/// through AVFoundation; tests hand in a double.
@preconcurrency
@MainActor
public protocol ClipPlaying: AnyObject {
  /// The entry whose audio is playing now; nil when nothing is.
  var playingID: UUID? { get }
  /// Plays `url` for entry `id`, or stops it if that entry is playing.
  func toggle(_ url: URL, id: UUID)
  func stop()
}
