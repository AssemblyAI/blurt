public import Foundation
import Synchronization

/// Storage for the user's text shortcuts (`TextShortcut`),
/// as one JSON list in `UserDefaults` — Blurt's key and Blurt's limits.
///
/// Has a setter for the same encoded-on-write reason as `StyleProfileStore`:
/// the JSON shape is the store's business, so the Settings sheet writes through
/// here and binds `@AppStorage` to `defaultsKey` only to observe it. The
/// pipeline reads `shortcuts` at every transcript (via the session's
/// `textShortcutsProvider`), so an edit applies to the next dictation.
/// `@unchecked Sendable`: `UserDefaults` is documented thread-safe by Apple.
public struct TextShortcutStore: @unchecked Sendable {
  /// `UserDefaults` key holding the JSON-encoded list. A `String` slot so
  /// `@AppStorage` can observe it, as with `StyleProfileStore.defaultsKey`.
  public static var defaultsKey: String { DefaultsKey.textShortcuts.key }

  /// How many shortcuts the user may define — generous, since each costs one
  /// alternation in a regex run once per dictation.
  public static let shortcutLimit = 200

  /// The most `Character`s a trigger may hold. A trigger is a spoken phrase, a
  /// few words at most; the cap keeps a pasted paragraph from becoming one.
  public static let triggerLimit = 60

  /// The most `Character`s an expansion may hold.
  public static let expansionLimit = 2_000

  /// The last raw slot value decoded and what it normalized to. Every
  /// dictation reads `shortcuts` (twice: the prompt's redaction and the
  /// expansion), and the slot changes only when the user edits the list, so
  /// the decode and normalization run once per edit rather than per read.
  /// Keyed on the raw string itself, so a write — through this store or
  /// behind its back — is a miss and decodes afresh. Static, since every
  /// store instance decodes a raw value the same way; a `Mutex` because it is
  /// read from the dictation actor and from `@MainActor` views alike.
  private static let decoded = Mutex<(raw: String, shortcuts: [TextShortcut])?>(nil)

  private let defaults: UserDefaults

  /// The user's shortcuts, in their own order, normalized on the way out as
  /// well as in so a hand-edited defaults value can't reach the expander raw.
  public var shortcuts: [TextShortcut] {
    get { shortcuts(decoding: defaults.string(forKey: Self.defaultsKey) ?? "") }
    nonmutating set {
      JSONText.write(Self.normalized(newValue), to: defaults, forKey: Self.defaultsKey)
    }
  }

  /// A store over `defaults`; tests pass an isolated suite.
  public init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
  }

  /// The one funnel every list passes through, on read and on write: trimmed
  /// fields within their caps, entries with a blank or unmatchable trigger or a
  /// blank expansion dropped, and triggers deduplicated by `TextShortcut.matchKey` (first
  /// wins — two expansions for one phrase could only ever apply one of them).
  /// Idempotent.
  static func normalized(_ shortcuts: [TextShortcut]) -> [TextShortcut] {
    var seen = Set<String>()
    var result: [TextShortcut] = []
    for shortcut in shortcuts {
      guard result.count < shortcutLimit,
        let trigger = shortcut.trigger.trimmedNonEmpty().map(clampedTrigger),
        let expansion = shortcut.expansion.trimmedNonEmpty().map(clampedExpansion),
        case let key = TextShortcut.matchKey(for: trigger), !key.isEmpty,
        seen.insert(key).inserted
      else { continue }
      result.append(TextShortcut(id: shortcut.id, trigger: trigger, expansion: expansion))
    }
    return result
  }

  /// The shortcuts behind a raw slot value a SwiftUI view has already observed
  /// — the same decode and normalization the getter uses. Blank or undecodable
  /// reads as no shortcuts.
  public func shortcuts(decoding raw: String) -> [TextShortcut] {
    guard !raw.isEmpty else {
      return []
    }
    if let hit = Self.decoded.withLock({ $0 }), hit.raw == raw {
      return hit.shortcuts
    }
    let fresh = JSONText.decode([TextShortcut].self, from: raw).map(Self.normalized) ?? []
    Self.decoded.withLock { $0 = (raw, fresh) }
    return fresh
  }
}
