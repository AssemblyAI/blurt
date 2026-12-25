public import Foundation

/// Persists the chosen `SoundPack` (by its `id`) in `UserDefaults`. Defaults to
/// the catalog's default voice when unset or when the stored id isn't one of its
/// voices. Same shape as `TriggerKeyStore`, plus the catalog — which the host
/// owns, since the engine ships no voices (see `SoundPackCatalog`).
///
/// The store stays in the engine even though the catalog left it, because its key
/// is a `DefaultsKey` case and that enum is the single roster
/// `PersistedSettings.resetAll` sweeps. Moving persistence host-side would have
/// stranded the sound setting outside every reset — the exact bug the roster was
/// created to prevent, twice.
/// `@unchecked Sendable`: `UserDefaults` is documented thread-safe by Apple.
public struct SoundPackStore: @unchecked Sendable {
  /// Which cues a store holds: dictation's, read-aloud's, or Control Your
  /// Mac's — each its own pair, so a read or a command never sounds like a
  /// dictation starting.
  public enum Cue: Sendable {
    case dictation, readAloud, command
  }

  /// UserDefaults key holding dictation's pack id. Public so SwiftUI views can
  /// observe it directly (e.g. `@AppStorage`) and re-render on change.
  public static var defaultsKey: String { DefaultsKey.soundPack.key }
  /// Read-aloud's pack id. Internal: no view observes it, so only `key` reads it.
  static var readAloudDefaultsKey: String { DefaultsKey.readAloudSoundPack.key }
  /// Control Your Mac's pack id, the same way.
  static var commandDefaultsKey: String { DefaultsKey.commandSoundPack.key }

  private let catalog: SoundPackCatalog
  private let defaults: UserDefaults
  private let key: String

  /// The chosen pack for this store's cue, falling back to the catalog's
  /// default when nothing valid is stored.
  public var soundPack: SoundPack {
    get {
      catalog.fromPersisted(defaults.string(forKey: key))
    }
    nonmutating set {
      defaults.set(newValue.id, forKey: key)
    }
  }

  /// `catalog` supplies the voices and what an unset setting means, so a
  /// read-aloud store is given a catalog defaulting to read-aloud's pack
  /// (`SoundPackCatalog.defaulting(to:)`).
  public init(catalog: SoundPackCatalog, cue: Cue = .dictation, defaults: UserDefaults = .standard) {
    self.catalog = catalog
    self.defaults = defaults
    self.key =
      switch cue {
      case .dictation:
        Self.defaultsKey

      case .readAloud:
        Self.readAloudDefaultsKey

      case .command:
        Self.commandDefaultsKey
      }
  }
}
