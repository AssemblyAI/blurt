import Foundation

/// Where the command key's records go: each command as it ended, and each
/// complaint about the last one ("that didn't work"). The router writes through
/// this rather than calling `DictationLog` itself, so a test can assert what
/// was logged — and so the switch it is gated on is read from the router's own
/// `UserDefaults`, not `.standard`, as the session's `Seams` log does.
///
/// Spelled with `var` properties so a test can build one from closures of its
/// own; production uses `gated(on:)`.
struct CommandLogSink: Sendable {
  /// Carries the router's `UserDefaults` into the `@Sendable` closures below.
  /// `@unchecked` because the SDK doesn't mark `UserDefaults` `Sendable`, though
  /// Apple documents it as thread-safe, and the closures only read from it.
  private struct SharedDefaults: @unchecked Sendable {
    let defaults: UserDefaults
  }

  /// Records a command as it ended (`DictationLog.appendCommand`).
  var command: @Sendable (DictationLog.CommandRecord) -> Void
  /// Records a complaint against the command it's about, if any
  /// (`DictationLog.appendFeedback`).
  var feedback: @Sendable (String, DictationLog.CommandRecord?) -> Void

  /// The developer-mode log, gated on the switch as `defaults` holds it.
  static func gated(on defaults: UserDefaults) -> Self {
    let shared = SharedDefaults(defaults: defaults)
    return Self(
      command: { record in
        DictationLog.appendCommand(record, store: SettingSwitch(.developerMode, defaults: shared.defaults))
      },
      feedback: { said, about in
        DictationLog.appendFeedback(
          said,
          about: about,
          store: SettingSwitch(.developerMode, defaults: shared.defaults)
        )
      }
    )
  }
}
