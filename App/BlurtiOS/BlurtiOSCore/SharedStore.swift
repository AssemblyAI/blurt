package import Foundation

// MARK: - Shared defaults

/// Typed access to shared keyboard preferences and vocabulary.
/// A value, handed to whatever reads or writes the group: `live` at the app's
/// and the keyboard's entry points, a throwaway suite of its own (`scratch`)
/// in each test. Nothing reaches the group through a global, so a test that
/// forgets an argument fails to compile rather than writing to the real suite
/// the installed app and keyboard share — and two tests running side by side
/// never see each other's records.
package nonisolated struct SharedStore: Sendable {
  /// `UserDefaults` is thread-safe by contract but isn't marked `Sendable`.
  private struct DefaultsBox: @unchecked Sendable {
    let defaults: UserDefaults
  }

  /// The App Group's defaults — what both processes read and write. Falls
  /// back to the process's own only where the group is out of reach (a
  /// keyboard without Full Access), so nothing crashes; nothing is shared then.
  package static let live = Self(defaults: UserDefaults(suiteName: BlurtShared.appGroup) ?? .standard)

  private let box: DefaultsBox
  /// Put in front of every Darwin signal this store posts or observes
  /// (`post`, `observe`): empty for `live`, so the two processes hear each
  /// other; a scratch store's own otherwise, because Darwin notifications are
  /// system-wide, and two tests posting one name would hear each other.
  package let signalPrefix: String

  package var defaults: UserDefaults { box.defaults }

  /// Settings › Haptic Feedback: on until switched off. The app's toggle writes
  /// the App Group itself, and the keyboard reads this at each haptic, so a
  /// change needs no signal.
  package var hapticFeedback: Bool {
    defaults.object(forKey: BlurtShared.Key.hapticFeedback) as? Bool ?? true
  }

  /// Whether an unfolded iPhone Duo splits the keyboard into thumb halves.
  /// Defaults to on; toggled from the keyboard menu.
  package var duoSplitKeyboard: Bool {
    defaults.object(forKey: BlurtShared.Key.duoSplitKeyboard) as? Bool ?? true
  }

  /// A store over `defaults`, posting and observing its signals under `signalPrefix`.
  package init(defaults: UserDefaults, signalPrefix: String = "") {
    box = DefaultsBox(defaults: defaults)
    self.signalPrefix = signalPrefix
  }

  /// A store over a throwaway suite of its own, with signals of its own — the
  /// engine's `freshDefaults()` for the App Group. What every unit test builds
  /// its types over, and what the app hands the coordinator when it is only
  /// hosting the tests, so nothing they write reaches the real group.
  package static func scratch(_ label: String = "scratch") -> Self {
    let name = "\(label)-\(UUID().uuidString)"
    guard let suite = UserDefaults(suiteName: name) else {
      // `init(suiteName:)` refuses only the app's bundle id and the global
      // domain; a UUID-suffixed name can be neither.
      preconditionFailure("could not create UserDefaults suite \(name)")
    }
    suite.removePersistentDomain(forName: name)
    return Self(defaults: suite, signalPrefix: "\(name).")
  }

  package func write<Value: Encodable>(_ value: Value, forKey key: String) {
    guard let data = try? JSONEncoder().encode(value) else {
      return
    }
    defaults.set(data, forKey: key)
  }

  package func read<Value: Decodable>(_ type: Value.Type, forKey key: String) -> Value? {
    guard let data = defaults.data(forKey: key) else {
      return nil
    }
    return try? JSONDecoder().decode(type, from: data)
  }

  package func remove(forKey key: String) {
    defaults.removeObject(forKey: key)
  }

  package func setDuoSplitKeyboard(_ enabled: Bool) {
    defaults.set(enabled, forKey: BlurtShared.Key.duoSplitKeyboard)
  }
}
