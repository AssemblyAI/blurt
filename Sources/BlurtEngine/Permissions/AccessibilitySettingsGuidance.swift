#if os(macOS)
  import Foundation

  /// OS-accurate labels and guidance for the System Settings pane that grants
  /// Blurt Accessibility trust (`kTCCServiceAccessibility`).
  ///
  /// macOS 27.3 split the old Privacy & Security › Accessibility list into two
  /// panes: **Accessibility** (strictly for entitled assistive technologies like
  /// screen readers) and **System & App Protection Override** (for automation
  /// and input utilities like Blurt, which must be added via `+` rather than
  /// toggled on directly). macOS 27.0–27.2 named the pane **Device Control and
  /// Data Access**, and macOS 15–26 named it **Accessibility**.
  ///
  /// Kept in the engine as a pure `OperatingSystemVersion` projection so every
  /// OS branch is unit-tested regardless of which macOS runs the test suite.
  public struct AccessibilitySettingsGuidance: Equatable, Sendable {
    /// Guidance for the macOS version currently running.
    public static var current: Self {
      resolve(osVersion: ProcessInfo.processInfo.operatingSystemVersion)
    }

    /// Short row title that fits beside "Open System Settings…" in the 480 pt
    /// setup window without truncating.
    public let rowTitle: String
    /// Waiting instructions shown after the user opens System Settings.
    public let waitingInstructions: String
    /// Hint shown if the grant still hasn't landed well after opening Settings.
    public let stuckHint: String
    /// User-facing `BlurtError.accessibilityPermissionMissing` copy.
    public let missingPermissionDescription: String

    /// Resolves the guidance for a given macOS version.
    static func resolve(osVersion: OperatingSystemVersion) -> Self {
      if osVersion.majorVersion > 27 || (osVersion.majorVersion == 27 && osVersion.minorVersion >= 3) {
        return Self(
          rowTitle: "Protection Override",
          waitingInstructions:
            "In System & App Protection Override, click +, pick Blurt, and allow Override System Protections.",
          stuckHint: "Make sure Blurt can control your entire Mac and all apps, or relaunch Blurt.",
          missingPermissionDescription:
            "Allow Blurt in System Settings › Privacy & Security › System & App Protection Override."
        )
      }
      if osVersion.majorVersion == 27 {
        return Self(
          rowTitle: "Device Control",
          waitingInstructions: "In System Settings, allow Blurt under Device Control and Data Access.",
          stuckHint: "If Blurt is already allowed, relaunch the app.",
          missingPermissionDescription:
            "Allow Blurt in System Settings › Privacy & Security › Device Control and Data Access."
        )
      }
      return Self(
        rowTitle: "Accessibility",
        waitingInstructions: "In System Settings, turn on Blurt under Accessibility.",
        stuckHint: "If Blurt is already on, relaunch the app.",
        missingPermissionDescription: "Allow Blurt to use Accessibility in System Settings."
      )
    }
  }
#endif
