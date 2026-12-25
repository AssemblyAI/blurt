/// The policy behind first-run setup: what counts as "fully configured", and how
/// briskly to poll the permissions that feed that answer.
///
/// Owned in the engine because none of it needs AppKit and all of it is a rule
/// rather than plumbing — `WizardController`, which applied it inline, has no
/// test target, so the gate and the cadence were covered by nothing.
public enum SetupReadiness: Sendable {
  /// The first incomplete requirement during first-run setup, in top-to-bottom
  /// wizard order, so the UI can highlight the next button the user needs to
  /// click.
  public enum Step: Equatable, Sendable {
    case apiKey
    case microphone
    case accessibility
  }

  /// Poll cadence while the user is still setting up: brisk, so a permission
  /// granted over in System Settings shows as "Granted" almost at once — the
  /// user is watching this window.
  public static let settingUpPollInterval: Duration = .seconds(1)

  /// Poll cadence once configured: coasting. The poll then only has to catch a
  /// rare revocation, so there's no reason to wake the main actor every second
  /// for the rest of the app's life.
  public static let readyPollInterval: Duration = .seconds(5)

  /// Whether the app is fully configured: every permission granted and an API
  /// key saved.
  ///
  /// The dictation shortcut is deliberately **not** part of this gate — it has a
  /// default binding and is rebound in Settings, so a shortcut change can never
  /// trap the user back in the wizard.
  public static func isReady(permissions: PermissionStatus, hasAPIKey: Bool) -> Bool {
    permissions.allGranted && hasAPIKey
  }

  /// The next unfinished setup step in wizard order, or `nil` when ready.
  public static func nextStep(permissions: PermissionStatus, hasAPIKey: Bool) -> Step? {
    if !hasAPIKey {
      return .apiKey
    }
    if !permissions.microphone {
      return .microphone
    }
    if !permissions.accessibility {
      return .accessibility
    }
    return nil
  }

  /// One readiness check for `DictationSession` out of several: the first
  /// blocker any of `checks` reports, in order, or nil when none does. How a
  /// host gates a press on more than one setup step (the API key and the
  /// microphone grant) through the session's single `readinessCheck`.
  @preconcurrency
  public static func pressBlocker(
    _ checks: (@Sendable () -> BlurtError?)...
  ) -> @Sendable () -> BlurtError? {
    { checks.lazy.compactMap { $0() }.first }
  }

  /// How long to wait before the next permission poll, given where setup stands.
  public static func pollInterval(isReady: Bool) -> Duration {
    isReady ? readyPollInterval : settingUpPollInterval
  }
}
