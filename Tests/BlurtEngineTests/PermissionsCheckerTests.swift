#if os(macOS)
  import AVFoundation
  import Foundation
  import Testing

  @testable import BlurtEngine

  @Suite("PermissionsChecker")
  struct PermissionsCheckerTests {
    /// Smoke tests, deliberately assertion-free: both entry points read
    /// process-global TCC state this host can't set, so all they can establish is
    /// that the real probes run without throwing or prompting. The behaviour they
    /// compose is covered above, against injected probes.
    @Suite("PermissionsChecker smoke")
    struct SmokeTests {
      @Test("the production check() runs against the real probes without prompting")
      func productionCheckRuns() {
        _ = PermissionsChecker.check()
        _ = PermissionsChecker.microphoneBlocker()
        _ = PermissionsChecker.isMicrophoneDenied()
        _ = AccessibilitySettingsGuidance.current
      }

      @Test("forceAccessibilityActivity runs without prompting")
      @MainActor
      func forceAccessibilityActivityRuns() {
        // Best-effort, side-effect-light (a read-only AX query against another
        // process). This is the registration half of the Accessibility flow —
        // `openAccessibilitySettings` opens System Settings on top.
        PermissionsChecker.forceAccessibilityActivity()
      }
    }

    /// Every combination of the two probes, so the field each one feeds is pinned.
    static let probeCases: [(mic: Bool, accessibility: Bool)] = [
      (true, true), (true, false), (false, true), (false, false),
    ]

    @Test("allGranted requires both microphone and accessibility")
    func allGrantedLogic() {
      #expect(PermissionStatus(microphone: true, accessibility: true).allGranted)
      #expect(!PermissionStatus(microphone: true, accessibility: false).allGranted)
      #expect(!PermissionStatus(microphone: false, accessibility: true).allGranted)
      #expect(!PermissionStatus(microphone: false, accessibility: false).allGranted)
    }

    @Test("PermissionStatus is value-equatable")
    func equatable() {
      let status = PermissionStatus(microphone: true, accessibility: false)
      let sameStatus = PermissionStatus(microphone: true, accessibility: false)
      #expect(status == sameStatus)
      #expect(
        PermissionStatus(microphone: true, accessibility: false)
          != PermissionStatus(microphone: false, accessibility: false))
    }

    @Test("check reports each probe in its own field", arguments: probeCases)
    func checkWiresProbesToFields(mic: Bool, accessibility: Bool) {
      // The one thing `check()` does that can be wrong: which probe feeds which
      // field. Driving both probes pins it — swap them and half these rows fail.
      #expect(
        PermissionsChecker.check(micGranted: { mic }, axTrusted: { accessibility })
          == PermissionStatus(microphone: mic, accessibility: accessibility))
    }

    @Test("the press-time microphone gate blocks exactly when the grant is missing")
    func microphoneBlockerFollowsTheGrant() {
      #expect(PermissionsChecker.microphoneBlocker(micGranted: true) == nil)
      #expect(PermissionsChecker.microphoneBlocker(micGranted: false) == .microphonePermissionMissing)
    }

    @Test("check consults both probes exactly once")
    func checkReadsEachProbeOnce() {
      // Each real probe is a TCC read on the permission-poll timer; re-reading one
      // per call would double that traffic for a struct with two fields.
      let micReads = Counter()
      let axReads = Counter()
      _ = PermissionsChecker.check(
        micGranted: {
          _ = micReads.next()
          return true
        },
        axTrusted: {
          _ = axReads.next()
          return true
        }
      )
      #expect(micReads.value == 1)
      #expect(axReads.value == 1)
    }

    @Test("isMicrophoneDenied is true only for the denied record permission")
    func microphoneDeniedMatchesOnlyDenied() {
      #expect(PermissionsChecker.isMicrophoneDenied(permission: .denied))
      #expect(!PermissionsChecker.isMicrophoneDenied(permission: .granted))
      #expect(!PermissionsChecker.isMicrophoneDenied(permission: .undetermined))
    }

    @Test("Settings URLs target Apple's PrivacySecurity extension and anchors")
    func settingsURLsTargetPrivacySecurityExtension() {
      #expect(
        PermissionsChecker.privacySecuritySettingsURL?.absoluteString
          == "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension"
      )
      #expect(
        PermissionsChecker.microphoneSettingsURL?.absoluteString
          == "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Microphone"
      )
      #expect(
        PermissionsChecker.accessibilitySettingsURL?.absoluteString
          == "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility"
      )
      #expect(
        PermissionsChecker.automationSettingsURL?.absoluteString
          == "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Automation"
      )
    }

    @Test("openAccessibilitySettings registers TCC activity before opening Privacy_Accessibility")
    func openAccessibilitySettingsOrdersRegistrationBeforeOpen() {
      var events: [String] = []
      PermissionsChecker.openAccessibilitySettings(
        registerActivity: { events.append("register") },
        open: { url in
          events.append("open:\(url.absoluteString)")
          return true
        }
      )
      #expect(
        events == [
          "register",
          "open:x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility",
        ]
      )
    }

    @Test("openSettingsPane falls back to top-level Privacy & Security when the deep link fails")
    func openSettingsPaneFallsBackToPrivacyRoot() {
      var opened: [URL] = []
      PermissionsChecker.openSettingsPane(PermissionsChecker.accessibilitySettingsURL) { url in
        opened.append(url)
        return opened.count > 1
      }
      #expect(
        opened.map(\.absoluteString) == [
          "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility",
          "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension",
        ]
      )
    }

    @Test("openSettingsPane stops after primary succeeds and avoids duplicate fallback opens")
    func openSettingsPaneDoesNotDuplicateOpen() {
      var primaryOnly: [URL] = []
      PermissionsChecker.openSettingsPane(PermissionsChecker.microphoneSettingsURL) { url in
        primaryOnly.append(url)
        return true
      }
      #expect(primaryOnly.count == 1)

      var sameFallback: [URL] = []
      PermissionsChecker.openSettingsPane(
        PermissionsChecker.privacySecuritySettingsURL,
        fallback: PermissionsChecker.privacySecuritySettingsURL
      ) { url in
        sameFallback.append(url)
        return false
      }
      #expect(sameFallback.count == 1)
    }

    @Test("AccessibilitySettingsGuidance names Accessibility on macOS 15 through 26")
    func guidancePreMacOS27() {
      for version in [
        OperatingSystemVersion(majorVersion: 15, minorVersion: 0, patchVersion: 0),
        OperatingSystemVersion(majorVersion: 26, minorVersion: 4, patchVersion: 0),
      ] {
        let guidance = AccessibilitySettingsGuidance.resolve(osVersion: version)
        #expect(guidance.rowTitle == "Accessibility")
        #expect(guidance.waitingInstructions.contains("Accessibility"))
        #expect(guidance.missingPermissionDescription.contains("Accessibility"))
      }
    }

    @Test("AccessibilitySettingsGuidance names Device Control and Data Access on macOS 27.0 through 27.2")
    func guidanceMacOS27Early() {
      for version in [
        OperatingSystemVersion(majorVersion: 27, minorVersion: 0, patchVersion: 0),
        OperatingSystemVersion(majorVersion: 27, minorVersion: 2, patchVersion: 1),
      ] {
        let guidance = AccessibilitySettingsGuidance.resolve(osVersion: version)
        #expect(guidance.rowTitle == "Device Control")
        #expect(guidance.waitingInstructions.contains("Device Control and Data Access"))
        #expect(guidance.missingPermissionDescription.contains("Device Control and Data Access"))
      }
    }

    @Test("AccessibilitySettingsGuidance names System & App Protection Override on macOS 27.3 and newer")
    func guidanceMacOS27Point3AndNewer() {
      for version in [
        OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0),
        OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 1),
        OperatingSystemVersion(majorVersion: 28, minorVersion: 0, patchVersion: 0),
      ] {
        let guidance = AccessibilitySettingsGuidance.resolve(osVersion: version)
        #expect(guidance.rowTitle == "Protection Override")
        #expect(guidance.waitingInstructions.contains("System & App Protection Override"))
        #expect(guidance.waitingInstructions.contains("+"))
        #expect(guidance.stuckHint.contains("entire Mac"))
        #expect(guidance.missingPermissionDescription.contains("System & App Protection Override"))
      }
    }
  }
#endif
