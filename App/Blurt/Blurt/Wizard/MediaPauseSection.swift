import AppKit
import BlurtEngine
import SwiftUI

/// The music pause's Automation permission. The pause itself is always on
/// (`MediaPauseController`), but a dictation never puts the consent prompt up,
/// so this is where a player that was never asked gets asked, and where one the
/// user refused is pointed at System Settings.
struct MediaPauseSection: View {
  /// Each player's Automation consent, read whenever the section appears or the
  /// app comes back to the front (from System Settings, say).
  @State private var consent: [MediaPlayerApp: AutomationConsent] = [:]
  /// The consent read in flight. Each read cancels the one before, so only the
  /// newest answer lands.
  @State private var consentRead: Task<Void, Never>?

  var body: some View {
    Section {
      SettingLabel(
        title: "Pause music while dictating",
        systemImage: "pause.circle",
        subtitle: "Pauses Spotify or Music while you speak, and resumes it when you stop."
      )
      .accessibilityIdentifier(UITestIdentifiers.pauseMediaRow)
    } footer: {
      // Only the consent notes: the panes don't scroll, and the row's subtitle
      // says what it does.
      consentNotes
    }
    .task { readConsent(prompting: false) }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
      readConsent(prompting: false)
    }
  }

  @ViewBuilder private var consentNotes: some View {
    let denied = players(.denied)
    let notAsked = players(.notAsked)
    if !denied.isEmpty {
      Text(
        "Blurt can't control \(denied). Allow it in System Settings › Privacy & Security › Automation."
      )
    }
    if !notAsked.isEmpty {
      // A running player never asked: a dictation won't ask, so ask here.
      HStack {
        Text("Blurt needs your permission to control \(notAsked).")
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
    // About to prompt: drop the old notes now, so one from before doesn't sit
    // beside the prompt it asks for.
    if prompting { consent = [:] }
    consentRead = Task {
      let answer = await MediaPauseController.consent(prompting: prompting)
      guard !Task.isCancelled else {
        return
      }
      consent = answer
    }
  }
}
