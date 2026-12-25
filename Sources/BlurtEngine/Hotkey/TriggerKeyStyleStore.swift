public import Foundation

/// Persists what each trigger key is set to (`TriggerKeyChoice`) — dictate
/// with a style, read the selection aloud, ask about it, or nothing — as set in
/// the Keys tab. Read through `TriggerKeyBindings`, which owns the defaults;
/// this is the one write, and it keeps the one rule the bindings rely on: when
/// any key dictates, the bound key is one of them.
///
/// Stored as one JSON object, keycode → choice (`TriggerKeyMap`), under its own
/// key so an install that never touches it reads as the defaults. The name and
/// raw key predate read and ask, when every entry was a style id.
/// `@unchecked Sendable`: `UserDefaults` is documented thread-safe by Apple.
public struct TriggerKeyStyleStore: @unchecked Sendable {
  /// Public so SwiftUI views can observe it directly (e.g. `@AppStorage`).
  public static var defaultsKey: String { DefaultsKey.triggerKeyStyles.key }

  private let defaults: UserDefaults

  /// A store over `defaults` (a suite of its own in tests).
  public init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
  }

  /// Sets `key`'s choice, keeping the one rule a write can break: when any key
  /// dictates, the bound key is one of them. Taking the bound key off
  /// dictation first moves the binding to the next dictating key — with none,
  /// it stays put and nothing dictates — and the first key to dictate again
  /// takes the binding. A choice equal to the key's default is stored as no
  /// entry, so a key set back to its default leaves nothing behind.
  public func setChoice(_ choice: TriggerKeyChoice, for key: TriggerKey) {
    let bindings = TriggerKeyBindings(defaults: defaults)
    var bound = bindings.bound
    if key == bound, choice.action != .dictate,
      let next = bindings.dictatingKeys.first(where: { $0 != key })
    {
      bound = next
    } else if choice.action == .dictate, bindings.dictationKey == nil {
      bound = key
    }
    if bound != bindings.bound { TriggerKeyStore(defaults: defaults).triggerKey = bound }
    let value = choice == TriggerKeyBindings.defaultChoice(for: key, bound: bound) ? nil : choice.raw
    TriggerKeyMap.set(value, for: key, in: Self.defaultsKey, defaults: defaults)
  }

  /// Gives `choice` to `key` alone, or with `key` nil to no key — the Keys
  /// tab's action rows, one key each. Every other key that held `choice` is
  /// turned off, and `key` gives up whatever it did before. Dictating with the
  /// main window's style also makes `key` the bound key, the one the ready
  /// screen names. None for the last dictating key leaves nothing dictating.
  public func assign(_ key: TriggerKey?, to choice: TriggerKeyChoice) {
    let before = TriggerKeyBindings(defaults: defaults)
    // Match the same action the Keys pane displays. A key whose style was
    // deleted now dictates with the current style, including when clearing it.
    let profiles = StyleProfileStore(defaults: defaults).profiles
    let holders = TriggerKey.allCases.filter { $0 != key && before.choice(for: $0, profiles: profiles) == choice }
    // `key` first, so the binding moves to it before a holder below gives it up.
    if let key {
      setChoice(choice, for: key)
      if choice == .dictate { TriggerKeyStore(defaults: defaults).triggerKey = key }
    }
    for holder in holders { setChoice(.off, for: holder) }
  }

  /// Releases any key bound directly to a deleted style `id`. Keys whose
  /// style was deleted would otherwise collapse onto `.dictate` alongside an
  /// existing dictation key, hiding the second key from Settings › Keys. If
  /// no other key dictates, the first released key stays `.dictate` so
  /// dictation is not silently unbound; all others are turned off.
  public func releaseDeletedStyle(id: StyleProfile.ID) {
    let raw = id.uuidString
    let bindings = TriggerKeyBindings(defaults: defaults)
    let matched = TriggerKey.allCases.filter { bindings.choice(for: $0) == .dictate(style: raw) }
    guard !matched.isEmpty else {
      return
    }
    let otherDictating = bindings.dictatingKeys.contains { !matched.contains($0) }
    for (index, key) in matched.enumerated() {
      let keepAsDictate = !otherDictating && index == 0
      setChoice(keepAsDictate ? .dictate : .off, for: key)
    }
  }
}
