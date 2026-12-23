import AVFoundation
import BlurtAssemblyAI
import BlurtEngine
import BlurtiOSCore
import SwiftUI

/// First run and Settings both recheck access after a permission prompt
/// or a trip to system settings. Each screen keeps its own permission state.
struct SetupChecklist: DynamicProperty {
  @AppStorage(AIConsent.defaultsKey)
  private var consentVersion = 0
  @State private(set) var microphoneGranted = AVAudioApplication.shared.recordPermission == .granted

  func refresh(_ coordinator: DictationCoordinator) {
    microphoneGranted = AVAudioApplication.shared.recordPermission == .granted
    coordinator.apiKey.refreshStatus()
    coordinator.account.refreshStatus()
  }

  func steps(for coordinator: DictationCoordinator) -> SetupSteps {
    SetupSteps(
      consented: consentVersion >= AIConsent.version,
      microphoneGranted: microphoneGranted,
      keyboard: coordinator.keyboardSetup,
      allow: coordinator.grantKeyboardConsent
    ) {
      refresh(coordinator)
      coordinator.publishKeyboardAccess()
    }
  }
}
