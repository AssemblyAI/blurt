public import Foundation

/// Persists the chosen `RewriteMode` as its raw value in `UserDefaults`. Reads
/// as Smart when unset or when the stored value isn't a known mode.
/// Read once at each press (`PressStyle.rewrite`), so a change applies to the
/// very next dictation. Same shape as `TriggerActivationStore`.
/// `@unchecked Sendable`: `UserDefaults` is documented thread-safe by Apple.
public struct RewriteModeStore: @unchecked Sendable {
  /// UserDefaults key holding the mode. Public so SwiftUI views can observe it
  /// directly (e.g. `@AppStorage`) and re-render on change.
  public static var defaultsKey: String { DefaultsKey.rewriteMode.key }

  private let defaults: UserDefaults

  /// The rewrite model dictation asks for; unset or unknown reads as the default.
  public var mode: RewriteMode {
    get { RewriteMode.fromPersisted(defaults.string(forKey: Self.defaultsKey) ?? "") }
    nonmutating set { defaults.set(newValue.rawValue, forKey: Self.defaultsKey) }
  }

  /// The effective mode for a press or a keyboard preferences snapshot.
  /// Turning enhancement off leaves the user's picker selection intact.
  public var enabledMode: RewriteMode? {
    SettingSwitch(.enhancedTranscripts, defaults: defaults).isEnabled ? mode : nil
  }

  /// A store over `defaults`; tests pass an isolated suite.
  public init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
  }
}
