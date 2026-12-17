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

  private var needsPermission: Bool {
    status.isSetUp && !status.isOn && consentVersion < AIConsent.version
  }

  var body: some View {
    Section {
      SessionControl(coordinator: coordinator, status: status)
      if let error = status.error ?? coordinator.window.lastError {
        note(error)
      }
      if coordinator.needsKey || coordinator.apiKey.isKeyRejected {
        note(coordinator.apiKey.isKeyRejected ? APIKeyDisplay.rejectedNote : "Add a key in Settings under Account.")
      }
      if !status.isSetUp {
        Button("Finish Setup", action: showSettings)
      } else if needsPermission {
        Button("Enable Keyboard Dictation") { reviewingPrivacy = true }
          .sheet(isPresented: $reviewingPrivacy) {
            ConsentView(allow: coordinator.grantKeyboardConsent) {
              // Dismissal leaves keyboard dictation off.
            }
          }
      }
    } footer: {
      Text(needsPermission ? "Review what Blurt sends to AssemblyAI before you dictate." : status.message)
        .foregroundStyle(BlurtBrand.muted)
    }
  }

  private func note(_ text: String) -> some View {
    Label(text, systemImage: "exclamationmark.triangle").labelStyle(.wrapping).font(.callout)
  }
}
