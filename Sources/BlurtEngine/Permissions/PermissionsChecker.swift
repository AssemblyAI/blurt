#if os(macOS)
  import AVFoundation
  import AppKit
  import ApplicationServices
  import Foundation

  /// Reads and requests the two grants Blurt runs on — the microphone and
  /// Accessibility — and opens System Settings where only the user can grant one.
  public enum PermissionsChecker: Sendable {
    /// System Settings URLs for Privacy & Security and its permission panes.
    /// `Privacy_Accessibility` resolves to Accessibility on macOS 15–26, Device
    /// Control and Data Access on macOS 27.0–27.2, and System & App Protection
    /// Override on macOS 27.3+ (whereas `Privacy_AccessibilityApps` is the
    /// assistive-tech-only pane Blurt can't use).
    static let privacySecuritySettingsURL = URL(
      staticString: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension"
    )
    static let microphoneSettingsURL = URL(
      staticString: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Microphone"
    )
    static let accessibilitySettingsURL = URL(
      staticString: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility"
    )
    static let automationSettingsURL = URL(
      staticString: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Automation"
    )

    /// The current grant state, read without prompting.
    public static func check() -> PermissionStatus {
      check(micGranted: { micGranted() }, axTrusted: { AXIsProcessTrusted() })
    }

    /// The composition `check()` performs, with both probes injected. The probes
    /// themselves read process-global TCC state the test host can't set, so with
    /// them hard-coded the only assertable claim about `check()` was that it
    /// doesn't crash — and the test that made it ended up restating `allGranted`'s
    /// own definition instead. Injected, the wiring is assertable: each probe's
    /// answer has to land in its own field, so a swapped pair fails.
    static func check(micGranted: () -> Bool, axTrusted: () -> Bool) -> PermissionStatus {
      PermissionStatus(
        microphone: micGranted(),
        accessibility: axTrusted()
      )
    }

    /// The press-time microphone gate for `DictationSession`'s readiness check:
    /// `.microphonePermissionMissing` when the grant is missing — revoked in
    /// System Settings, reset with `tccutil`, or invalidated by a signing change
    /// — so the press is refused before `.connecting`, as a setup blocker the
    /// host routes to its permission step, instead of failing later in the
    /// capture build as a generic red "Audio capture failed". A status read: it
    /// opens no device and never prompts.
    public static func microphoneBlocker() -> BlurtError? {
      microphoneBlocker(micGranted: micGranted())
    }

    /// `microphoneBlocker()` with the probe's answer injected, for the same
    /// reason `check(micGranted:axTrusted:)` takes its probes.
    static func microphoneBlocker(micGranted: Bool) -> BlurtError? {
      micGranted ? nil : .microphonePermissionMissing
    }

    private static func micGranted() -> Bool {
      AVAudioApplication.shared.recordPermission == .granted
    }

    /// True when the user has already declined (or revoked) Microphone access,
    /// so `requestMicrophone()` will not present the system prompt and the UI
    /// should lead directly with "Open System Settings…".
    public static func isMicrophoneDenied() -> Bool {
      isMicrophoneDenied(permission: AVAudioApplication.shared.recordPermission)
    }

    /// `isMicrophoneDenied()` with the record-permission reading injected.
    static func isMicrophoneDenied(permission: AVAudioApplication.recordPermission) -> Bool {
      permission == .denied
    }

    /// Shows the system's microphone prompt (once: the status is fixed after
    /// it), answering whether access is granted.
    public static func requestMicrophone() async -> Bool {
      await AVAudioApplication.requestRecordPermission()
    }

    /// Opens System Settings to Privacy & Security › Microphone. The fallback
    /// when the in-app `requestMicrophone()` prompt can't grant access — the
    /// user declined it, or the system won't re-present it once the status is
    /// determined — so the Microphone row still has a way forward, mirroring
    /// the Accessibility row's "open Settings" flow rather than being a dead-end
    /// button.
    @preconcurrency
    @MainActor
    public static func openMicrophoneSettings() {
      openSettingsPane(microphoneSettingsURL) { NSWorkspace.shared.open($0) }
    }

    /// Opens System Settings to Privacy & Security › Automation, where the user
    /// can re-enable Spotify/Music playback pausing after declining the prompt.
    @preconcurrency
    @MainActor
    public static func openAutomationSettings() {
      openSettingsPane(automationSettingsURL) { NSWorkspace.shared.open($0) }
    }

    /// Trigger the Accessibility permission flow:
    /// 1. Make a *real* AX-protected call against another app's UI tree —
    ///    this registers Blurt in TCC (populating the Accessibility list on
    ///    macOS 15–26, and `+` › Recently Requested inside System & App
    ///    Protection Override on macOS 27.3+).
    /// 2. Open the Privacy & Security pane directly (`Privacy_Accessibility`),
    ///    falling back to the top-level Privacy & Security pane if the deep link
    ///    is rejected. We deliberately avoid `AXIsProcessTrustedWithOptions`
    ///    with `AXTrustedCheckOptionPrompt`: on macOS 27.3+ it fails to open
    ///    System & App Protection Override, and on earlier macOS versions it
    ///    adds a redundant modal prompt that stops showing after dismissal.
    @preconcurrency
    @MainActor
    public static func openAccessibilitySettings() {
      openAccessibilitySettings(
        registerActivity: { forceAccessibilityActivity() },
        open: { NSWorkspace.shared.open($0) }
      )
    }

    /// `openAccessibilitySettings()` with activity registration and URL opening
    /// injected so unit tests can pin the ordering, deep-link URL, and fallback.
    static func openAccessibilitySettings(
      registerActivity: () -> Void,
      open: (URL) -> Bool
    ) {
      registerActivity()
      openSettingsPane(accessibilitySettingsURL, open: open)
    }

    /// Opens `primary` in System Settings, falling back to `fallback` (the
    /// top-level Privacy & Security pane) when `primary` can't be opened.
    static func openSettingsPane(
      _ primary: URL,
      fallback: URL = privacySecuritySettingsURL,
      open: (URL) -> Bool
    ) {
      if open(primary) {
        return
      }
      if fallback != primary {
        _ = open(fallback)
      }
    }

    /// Makes a *real* AX-protected call against another app's UI tree — what
    /// reliably registers Blurt in TCC (populating the Accessibility list on
    /// macOS 15–26, and `+` › Recently Requested inside System & App Protection
    /// Override on macOS 27.3+), and the first step of
    /// `openAccessibilitySettings`. Internal rather than private so the engine
    /// tests can exercise it directly, without launching System Settings.
    @MainActor
    static func forceAccessibilityActivity() {
      // AX reads against our own pid are NOT TCC-protected — apps can always
      // read their own UI. We must target a different process so tccd sees
      // a denied request and registers Blurt in the Accessibility list.
      // `frontmostApplication` is Blurt itself when this runs from a
      // button in our own window, which is why prior versions never worked.
      let myPid = ProcessInfo.processInfo.processIdentifier
      let others = NSWorkspace.shared.runningApplications.filter { app in
        app.processIdentifier > 0 && app.processIdentifier != myPid
      }
      let target =
        others.first { $0.bundleIdentifier == "com.apple.finder" }
        ?? others.first { $0.activationPolicy == .regular }
        ?? others.first
      guard let pid = target?.processIdentifier else {
        return
      }
      _ = AXRead.value(AXUIElementCreateApplication(pid), kAXFocusedUIElementAttribute)
    }
  }
#endif
