public import Foundation

/// Persists each trigger key's own start/stop cue voice, as set in the Sounds
/// tab: keycode → `SoundPack.id`, one JSON object (`TriggerKeyMap`).
///
/// Ids only — the voices are the host's (`CueCatalogs`): a key's entry is
/// decoded against them, and a key with no entry follows its action's own cue
/// setting (`SoundPackStore`). That fallback is why an untouched install sounds
/// exactly as it did before keys had sounds of their own.
public struct TriggerKeySoundStore {
  /// Public so SwiftUI views can observe it directly (e.g. `@AppStorage`).
  public static var defaultsKey: String { DefaultsKey.triggerKeySounds.key }

  private let defaults: UserDefaults

  /// A store over `defaults` (a suite of its own in tests).
  public init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
  }

  /// Every key's stored pack id, from a raw slot value a view has observed.
  public static func soundIDs(decoding raw: String) -> [TriggerKey: String] {
    TriggerKeyMap.decode(raw)
  }

  /// A key's cue voice: `id`, the one stored for it, decoded against the
  /// catalog (every cue's holds the same voices); or, with none, its action's
  /// cue setting (`TriggerKeyAction.cue`), under that cue's own default — so a
  /// key nobody has given a voice sounds as it did before keys had their own.
  public static func soundPack(
    id: String?, action: TriggerKeyAction, catalogs: CueCatalogs, defaults: UserDefaults = .standard
  ) -> SoundPack {
    guard let id else {
      return SoundPackStore(catalog: catalogs.catalog(for: action.cue), cue: action.cue, defaults: defaults).soundPack
    }
    return catalogs.dictation.fromPersisted(id)
  }

  /// `key`'s stored pack id, or nil when it follows its action's setting.
  public func soundID(for key: TriggerKey) -> String? {
    Self.soundIDs(decoding: defaults.string(forKey: Self.defaultsKey) ?? "")[key]
  }

  /// Sets `key`'s pack id; nil removes the entry, so it follows its action's
  /// setting again.
  public func setSoundID(_ id: String?, for key: TriggerKey) {
    var entries = Self.soundIDs(decoding: defaults.string(forKey: Self.defaultsKey) ?? "")
    entries[key] = id
    TriggerKeyMap.write(entries, to: Self.defaultsKey, in: defaults)
  }

  /// `key`'s cue voice, from the stored settings (`soundPack(id:action:catalogs:defaults:)`).
  public func soundPack(for key: TriggerKey, catalogs: CueCatalogs) -> SoundPack {
    let action = TriggerKeyBindings(defaults: defaults).action(for: key)
    return Self.soundPack(id: soundID(for: key), action: action, catalogs: catalogs, defaults: defaults)
  }
}
