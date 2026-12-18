import AVFoundation
import SwiftUI

/// First run and Settings both recheck access after a permission prompt
/// or a trip to system settings. Each screen keeps its own permission state.
struct SetupChecklist: DynamicProperty {
  @State private(set) var microphoneGranted = AVAudioApplication.shared.recordPermission == .granted

  func refresh(_ coordinator: DictationCoordinator) {
    microphoneGranted = AVAudioApplication.shared.recordPermission == .granted
    coordinator.apiKey.refreshStatus()
    coordinator.account.refreshStatus()
  }

  func steps(for coordinator: DictationCoordinator) -> SetupSteps {
    SetupSteps(microphoneGranted: microphoneGranted, keyboardSeen: coordinator.keyboardReady) {
      refresh(coordinator)
    }
  }
}
