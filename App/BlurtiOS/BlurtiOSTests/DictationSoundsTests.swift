import BlurtEngine
import Foundation
import Testing

@testable import BlurtiOS

@Suite("Dictation sounds")
struct DictationSoundsTests {
  @Test("Each Mac voice ships both cues in the iPhone app")
  func resources() throws {
    let catalog = SoundPackCatalog.blurt
    #expect(!catalog.groups.isEmpty)
    for group in catalog.groups {
      for pack in catalog.voices(in: group) {
        for name in [pack.startFileName, pack.stopFileName] {
          let stem = try #require(name)
          #expect(Bundle.main.url(forResource: stem, withExtension: "m4a") != nil, "Missing \(stem)")
        }
      }
    }
  }

  @Test("Selecting None persists the silent cue preference")
  func selection() {
    let defaults = freshDefaults()
    let store = SoundPackStore(catalog: .blurt, defaults: defaults)
    let sounds = DictationSounds(defaults: defaults)
    #expect(store.soundPack.label == "Orchestra")
    sounds.select(.silent)
    #expect(SoundPackStore(catalog: .blurt, defaults: defaults).soundPack == .silent)
  }
}
