// mutate-not-target: Schedules real cue playback. The unit suite cannot observe which sound played.
import BlurtEngine
import Foundation

/// Keep playback in the app. A selection previews the same pair that the
/// next recording uses. A new selection or a recording overtakes a preview.
final class DictationSounds {
  private let store: SoundPackStore
  private let cues: CuePair
  private var preview: Task<Void, Never>?
  private var recording = false

  init(defaults: UserDefaults) {
    let sounds = SoundPackStore(catalog: .blurt, defaults: defaults)
    store = sounds
    cues = CuePair { sounds.soundPack }
  }

  func load() {
    Task { [cues] in await cues.load() }
  }

  func select(_ pack: SoundPack) {
    guard !recording else {
      return
    }
    store.soundPack = pack
    preview?.cancel()
    preview = Task { [cues] in await cues.preview() }
  }

  func start() {
    recording = true
    preview?.cancel()
    cues.playStart()
  }

  func stop() {
    recording = false
    cues.playStop()
  }
}
