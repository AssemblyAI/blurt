import Foundation
import Testing

@testable import BlurtEngine

/// Each trigger key's own cue voice (`TriggerKeySoundStore`): absent until set,
/// per key, and removable back to "follow the action's setting".
@Suite("TriggerKeySoundStore")
struct TriggerKeySoundStoreTests {
  private static let brass = SoundPack(id: "rom1a-0", label: "Brass 1", group: "DX7")
  private static let clav = SoundPack(id: "rom1a-19", label: "Clav 1", group: "DX7")
  private static let juno = SoundPack(id: "juno-0", label: "Brass", group: "Juno-106")
  /// Three voices, each cue defaulting to its own.
  private static let catalogs: CueCatalogs = {
    let voices = SoundPackCatalog(voices: [brass, clav, juno], defaultVoiceID: "rom1a-0")
    return CueCatalogs(
      dictation: voices, readAloud: voices.defaulting(to: "juno-0"), command: voices.defaulting(to: "rom1a-19")
    )
  }()

  private let defaults = freshDefaults()
  private var store: TriggerKeySoundStore { TriggerKeySoundStore(defaults: defaults) }

  @Test("an untouched install stores nothing, so every key follows its action")
  func untouched() {
    #expect(defaults.string(forKey: TriggerKeySoundStore.defaultsKey) == nil)
    for key in TriggerKey.allCases { #expect(store.soundID(for: key) == nil) }
  }

  @Test("a key's voice is its own and sticks")
  func perKey() {
    store.setSoundID("juno-0", for: .leftOption)
    store.setSoundID("none", for: .rightCommand)
    #expect(store.soundID(for: .leftOption) == "juno-0")
    #expect(store.soundID(for: .rightCommand) == "none")
    #expect(store.soundID(for: .leftControl) == nil)
    let raw = defaults.string(forKey: TriggerKeySoundStore.defaultsKey) ?? ""
    #expect(TriggerKeySoundStore.soundIDs(decoding: raw) == [.leftOption: "juno-0", .rightCommand: "none"])
  }

  @Test("clearing a key's voice removes only its entry")
  func clear() {
    store.setSoundID("juno-0", for: .leftOption)
    store.setSoundID("rom1a-7", for: .leftControl)
    store.setSoundID(nil, for: .leftOption)
    #expect(store.soundID(for: .leftOption) == nil)
    #expect(store.soundID(for: .leftControl) == "rom1a-7")
  }

  @Test("a key with no voice of its own follows its action's cue setting, under that cue's default")
  func followsItsAction() {
    #expect(
      TriggerKeySoundStore.soundPack(id: nil, action: .dictate, catalogs: Self.catalogs, defaults: defaults)
        == Self.brass)
    #expect(
      TriggerKeySoundStore.soundPack(id: nil, action: .ask, catalogs: Self.catalogs, defaults: defaults) == Self.brass)
    #expect(
      TriggerKeySoundStore.soundPack(id: nil, action: .readAloud, catalogs: Self.catalogs, defaults: defaults)
        == Self.juno)
    #expect(
      TriggerKeySoundStore.soundPack(id: nil, action: .command, catalogs: Self.catalogs, defaults: defaults)
        == Self.clav)
    SoundPackStore(catalog: Self.catalogs.readAloud, cue: .readAloud, defaults: defaults).soundPack = Self.clav
    #expect(
      TriggerKeySoundStore.soundPack(id: nil, action: .readAloud, catalogs: Self.catalogs, defaults: defaults)
        == Self.clav)
  }

  @Test("a key's own voice wins over its action's, decoded against the catalog")
  func ownVoiceWins() {
    #expect(TriggerKeySoundStore.soundPack(id: "rom1a-19", action: .readAloud, catalogs: Self.catalogs) == Self.clav)
    #expect(TriggerKeySoundStore.soundPack(id: "none", action: .dictate, catalogs: Self.catalogs) == .silent)
  }

  @Test("a key's voice reads its stored entry and its action from the same settings")
  func fromSettings() {
    // Left ⌥ reads aloud on an untouched install.
    #expect(store.soundPack(for: .leftOption, catalogs: Self.catalogs) == Self.juno)
    store.setSoundID("rom1a-19", for: .leftOption)
    #expect(store.soundPack(for: .leftOption, catalogs: Self.catalogs) == Self.clav)
    #expect(store.soundPack(for: .rightCommand, catalogs: Self.catalogs) == Self.brass)
  }
}
