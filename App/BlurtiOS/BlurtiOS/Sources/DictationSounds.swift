// mutate-not-target: Schedules real cue playback. The unit suite cannot observe which sound played.
import BlurtEngine
import Foundation

/// Keep playback in the app. A selection previews the same pair that the
/// next recording uses. A new selection cancels the previous preview.
final class DictationSounds {
  private let store: SoundPackStore
  private let cues: CuePair
  private var preview: Task<Void, Never>?

  init(defaults: UserDefaults) {
    let sounds = SoundPackStore(catalog: .blurt, defaults: defaults)
    store = sounds
    cues = CuePair { sounds.soundPack }
  }

  func select(_ pack: SoundPack) {
    store.soundPack = pack
    preview?.cancel()
    preview = Task { [cues] in await cues.preview() }
  }
}
