import AppKit
import BlurtEngine
import OSLog
import SwiftUI

/// The music pause's switch, off by default. Turning it on is the natural moment
/// to ask for the Automation permission the pause needs — a dictation never puts
/// that prompt up — and the footer follows up on a player refused or never asked.
struct MediaPauseSection: View {
  @AppStorage(setting: .mediaPause)
  private var pauseMedia: Bool
  /// Each player's Automation consent, read whenever the section appears, the
  /// app comes back to the front (from System Settings, say), or the switch
  /// turns on — so the note is right after a relaunch too.
  @State private var consent: [MediaPlayerApp: AutomationConsent] = [:]
  /// The consent read in flight. Each read cancels the one before, so only the
  /// newest answer lands: one answered after the switch went off can't bring
  /// back a note.
  @State private var consentRead: Task<Void, Never>?

  var body: some View {
    Section {
      SettingLabel(
        title: "Pause music while dictating",
        systemImage: "pause.circle",
        subtitle: "Blurt resumes playback in Spotify or Music when you finish."
      )
      .toggle(isOn: $pauseMedia)
      .accessibilityIdentifier(UITestIdentifiers.pauseMediaToggle)
      // Ask for Automation consent now, not mid-dictation.
      .onChange(of: pauseMedia) { _, isOn in readConsent(prompting: isOn) }
    } header: {
      Text("Playback")
    } footer: {
      if pauseMedia { consentNotes }
    }
    .task {
      readConsent(prompting: false)
      for await _ in NotificationCenter.default.notifications(named: NSApplication.didBecomeActiveNotification) {
        readConsent(prompting: false)
      }
    }
  }

  @ViewBuilder private var consentNotes: some View {
    let denied = players(.denied)
    let notAsked = players(.notAsked)
    if !denied.isEmpty {
      HStack {
        Text(
          "To pause \(denied), allow Blurt to control it in System Settings › Privacy & Security › Automation."
        )
        Button("Open System Settings…") { PermissionsChecker.openAutomationSettings() }
      }
    }
    if !notAsked.isEmpty {
      // A player opened after the switch went on: a dictation won't ask, so ask here.
      HStack {
        Text("Allow Blurt to pause and resume playback in \(notAsked).")
        Button("Allow…") { readConsent(prompting: true) }
      }
    }
  }

  /// The players with `state`, named for a sentence: "Spotify or Music".
  private func players(_ state: AutomationConsent) -> String {
    MediaPlayerApp.allCases.filter { consent[$0] == state }.map(\.rawValue).formatted(.list(type: .or))
  }

  private func readConsent(prompting: Bool) {
    consentRead?.cancel()
    // Off, or about to prompt: drop the old notes now, so one from before
    // doesn't sit under a switch that's off or beside the prompt it asks for.
    if !pauseMedia || prompting { consent = [:] }
    guard pauseMedia else {
      return
    }
    consentRead = Task {
      let answer = await MediaPauseController.consent(prompting: prompting)
      guard !Task.isCancelled else {
        return
      }
      consent = answer
    }
  }
}
