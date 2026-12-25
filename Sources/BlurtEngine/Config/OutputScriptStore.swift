public import Foundation

/// Persists the chosen `OutputScript` as its raw value in `UserDefaults`. Reads
/// as Native when unset or when the stored value isn't a known script.
/// Read once at each press (`PressStyle.script`), so a change applies to the
/// very next dictation. Same shape as `RewriteModeStore`.
/// `@unchecked Sendable`: `UserDefaults` is documented thread-safe by Apple.
public struct OutputScriptStore: @unchecked Sendable {
  /// UserDefaults key holding the script. Public so SwiftUI views can observe it
  /// directly (e.g. `@AppStorage`) and re-render on change.
  public static var defaultsKey: String { DefaultsKey.outputScript.key }

  /// The script dictation asks the rewrite for; unset or unknown reads as Native.
  /// Written only by the Settings picker, through this setter.
  public var script: OutputScript {
    get {
      let raw = defaults.string(forKey: Self.defaultsKey)
      return raw.map(OutputScript.fromPersisted) ?? .native
    }
    nonmutating set { defaults.set(newValue.rawValue, forKey: Self.defaultsKey) }
  }

  private let defaults: UserDefaults

  /// A store over `defaults`; tests pass an isolated suite.
  public init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
  }
}
