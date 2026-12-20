import BlurtDesign
import BlurtEngine
import BlurtiOSCore
import SwiftUI

/// The session switch follows the same readiness record as the keyboard.
struct HomeHero: View {
  var coordinator: DictationCoordinator
  let status: HomeStatus
  let showSettings: () -> Void

  @AppStorage(AIConsent.defaultsKey)
  private var consentVersion = 0
  @State private var reviewingPrivacy = false

  private var needsPrivacyReview: Bool {
    coordinator.connected && !status.isOn && consentVersion < AIConsent.version
  }

  private var instruction: String {
    // Finish Setup leads to the privacy review before the microphone and keyboard steps.
    if needsPrivacyReview {
      return "Review what Blurt sends to AssemblyAI before you dictate."
    }
    if !status.isOn, status.isSetUp, coordinator.window.lastError != nil {
      return "Check your microphone, then turn on Dictation Session again."
    }
    // Setup is done, so "Connect" would read as a first run. An open session
    // stays open while the account renews the key, but tapping the mic would fail.
    if coordinator.apiKey.isKeyRejected {
      return "Reconnect to AssemblyAI in Settings."
    }
    return status.message
  }

  var body: some View {
    Section {
      SessionControl(coordinator: coordinator, status: status)
      if let error = status.error ?? coordinator.window.lastError {
        note(error)
      }
      if coordinator.needsKey || coordinator.apiKey.isKeyRejected {
        note(coordinator.apiKey.isKeyRejected ? APIKeyDisplay.rejectedNote : "Add an API key in Settings › Account.")
      }
      if !status.isSetUp {
        // A rejected key is not unfinished setup: name what Settings offers.
        Button(coordinator.apiKey.isKeyRejected ? "Reconnect to AssemblyAI" : "Finish Setup", action: showSettings)
      } else if needsPrivacyReview {
        Button("Review Dictation Privacy") { reviewingPrivacy = true }
          .sheet(isPresented: $reviewingPrivacy) {
            ConsentView(allow: coordinator.grantKeyboardConsent) {
              // Dismissal leaves keyboard dictation off.
            }
          }
      }
    } footer: {
      Text(instruction)
        .foregroundStyle(BlurtBrand.muted)
    }
  }

  private func note(_ text: String) -> some View {
    Label(text, systemImage: "exclamationmark.triangle").labelStyle(.wrapping).font(.callout)
  }
}
