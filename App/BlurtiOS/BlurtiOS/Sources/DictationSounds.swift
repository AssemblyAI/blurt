// mutate-not-target: Schedules real cue playback. The unit suite cannot observe which sound played.
import AVFoundation
import BlurtEngine
import Foundation
import os

/// Keep playback in the app. A selection previews the same pair that the
/// next recording uses. A new selection cancels the previous preview.
final class DictationSounds {
  nonisolated private static let log = HostIdentity.current.logger("Sounds")

  private let store: SoundPackStore
  private let cues: CuePair
  private var preview: Task<Void, Never>?

  init(defaults: UserDefaults) {
    let sounds = SoundPackStore(catalog: .blurt, defaults: defaults)
    store = sounds
    cues = CuePair { sounds.soundPack }
  }

  /// The default category lets the Ring/Silent switch mute a preview. This one
  /// doesn't, and mixes so a preview leaves music playing. Off the main actor:
  /// a session call can wait for the audio server.
  @concurrent
  nonisolated private static func allowOnSilent() async {
    do {
      try AVAudioSession.sharedInstance().setCategory(.playback, options: .mixWithOthers)
    } catch {
      log.error("sound preview category refused: \(error.localizedDescription, privacy: .public)")
    }
  }

  func select(_ pack: SoundPack) {
    store.soundPack = pack
    preview?.cancel()
    preview = Task { [cues] in
      await Self.allowOnSilent()
      await cues.preview()
    }
  }
}
