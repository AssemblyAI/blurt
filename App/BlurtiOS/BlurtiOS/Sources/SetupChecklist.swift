import BlurtiOSCore
import SwiftUI

/// First run, Dictation and Settings all project the same live setup state
/// from `DictationCoordinator` plus the app's consent storage.
struct SetupChecklist: DynamicProperty {
  @AppStorage(AIConsent.defaultsKey)
  private var consentVersion = 0

  func steps(for coordinator: DictationCoordinator) -> SetupSteps {
    SetupSteps(
      consented: consentVersion >= AIConsent.version,
      microphone: coordinator.microphoneAccess,
      keyboard: coordinator.keyboardSetup,
      allow: coordinator.grantKeyboardConsent,
      refresh: coordinator.refreshSetup
    )
  }
}
