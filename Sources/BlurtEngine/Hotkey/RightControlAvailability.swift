public import Foundation

/// Whether this Mac has ever reported a right ⌃ press. Apple's built-in and Magic
/// keyboards have no right ⌃, so the Keys tab lists it disabled — "Right Control
/// (press once to enable)" — until a press has been seen: a user can't bind an
/// action to a key their keyboard can't press, and one whose keyboard has it
/// learns how to turn it on. The hotkey tap calls `markSeen()` on the first
/// right-⌃ `flagsChanged` it observes.
/// `@unchecked Sendable`: `UserDefaults` is documented thread-safe by Apple.
public struct RightControlAvailability: @unchecked Sendable {
  /// A key as a key pop-up lists it.
  public struct MenuEntry: Equatable, Sendable {
    /// The item's title.
    public let title: String
    /// Whether the item can be chosen.
    public let isEnabled: Bool
  }

  /// UserDefaults key holding the flag. Public so the Keys tab can observe it
  /// with `@AppStorage` and enable the key the moment it is first pressed.
  public static var defaultsKey: String { DefaultsKey.rightControlSeen.key }

  private let defaults: UserDefaults

  /// True once a right-⌃ press has been seen.
  public var isSeen: Bool { defaults.bool(forKey: Self.defaultsKey) }

  /// A store over `defaults` (a suite of its own in tests).
  public init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
  }

  /// How a key pop-up lists `key`: every key by its spoken name, except right ⌃
  /// before a press of it has been seen, which is disabled and says how to
  /// enable it.
  public static func menuEntry(for key: TriggerKey, rightControlSeen: Bool) -> MenuEntry {
    guard key == .rightControl, !rightControlSeen else {
      return MenuEntry(title: key.spokenName, isEnabled: true)
    }
    return MenuEntry(title: "\(key.spokenName) (press once to enable)", isEnabled: false)
  }

  /// Records that a right-⌃ press has been seen.
  public func markSeen() {
    defaults.set(true, forKey: Self.defaultsKey)
  }
}
