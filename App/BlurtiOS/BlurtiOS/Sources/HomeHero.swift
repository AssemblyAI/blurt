import BlurtDesign
import BlurtEngine
import BlurtiOSCore
import SwiftUI

/// The session card: "Session on" or "Session
/// off" with the switch that turns it on and off, one line about it, and
/// "Try it here", a box to try the Blurt keyboard in without leaving the app
/// (`TryItBox`). The phases of a dictation stay on the keyboard, where the user
/// is typing; only a failure is said here.
struct HomeHero: View {
  var coordinator: DictationCoordinator
  let status: HomeStatus

  var body: some View {
    VStack(alignment: .leading, spacing: DesignTokens.Metrics.appHeroGap) {
      if coordinator.startedFromKeyboard, status.isOn {
        ReturnHint()
      }
      sessionLine
      TryItBox()
      if let error = status.error ?? coordinator.window.lastError {
        note(error)
      }
      if coordinator.needsKey {
        note(
          coordinator.apiKey.isKeyRejected
            ? APIKeyDisplay.rejectedNote
            : "Add your API key first (Settings → Account)."
        )
      }
      if coordinator.needsFullAccess {
        note("The Blurt keyboard needs Full Access to dictate: Settings › Apps › Blurt › Keyboards.")
      }
    }
    .padding(DesignTokens.Metrics.appCardPad)
    .frame(maxWidth: .infinity, alignment: .leading)
    .card(radius: DesignTokens.Metrics.radiusHero)
  }

  /// The session and its line read as one thing, so they sit close.
  private var sessionLine: some View {
    VStack(alignment: .leading, spacing: DesignTokens.Metrics.appLineGap) {
      HStack {
        Eyebrow(status.label, color: status.isOn ? BlurtBrand.accent : BlurtBrand.muted)
        Spacer()
        if coordinator.microphoneDenied {
          Button("Open Settings") { SystemSettings.open() }
            .buttonStyle(BrandButtonStyle())
            .fixedSize()
        } else {
          Toggle("Session", isOn: session)
            .labelsHidden()
            .tint(BlurtBrand.accent)
            .disabled(!coordinator.apiKey.hasAPIKey || coordinator.apiKey.isKeyRejected)
        }
      }
      Text(status.message)
        .bodyFont(DesignTokens.Typography.sizeBody)
        .foregroundStyle(BlurtBrand.text)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  /// The switch is the session, which is the listening window as its record
  /// says it (opening, open or paused): on opens it (with its key, consent
  /// and microphone gates), off closes it and keeps it closed until the user
  /// asks again (`SessionAutoStart`).
  private var session: Binding<Bool> {
    Binding(
      get: { status.isOn },
      set: { on in
        if on {
          Task { await coordinator.turnSessionOn() }
        } else {
          coordinator.turnSessionOff()
        }
      }
    )
  }

  private func note(_ text: String) -> some View {
    Text(text).bodyFont(DesignTokens.Typography.sizeCaption).foregroundStyle(BlurtBrand.errorOrange)
  }
}
