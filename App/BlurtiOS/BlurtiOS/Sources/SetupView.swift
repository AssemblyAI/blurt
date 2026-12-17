import AVFoundation
import BlurtDesign
import BlurtiOSCore
import SwiftUI

/// Connect first. Microphone access and keyboard setup can be finished later.
struct SetupView: View {
  var coordinator: DictationCoordinator
  @Environment(\.scenePhase)
  private var scenePhase
  @AppStorage(SetupProgress.finishedKey)
  private var finished = false
  @State private var microphoneGranted = AVAudioApplication.shared.recordPermission == .granted

  private var complete: Bool { microphoneGranted && coordinator.keyboardReady }

  var body: some View {
    NavigationStack {
      Group {
        if coordinator.connected {
          Form {
            introduction()
            activeSession
            SetupSteps(
              microphoneGranted: microphoneGranted,
              keyboardSeen: coordinator.keyboardReady,
              refresh: refresh
            )
            continueSection()
          }
          .compactForm()
          .clipped()
          .background(Color(uiColor: .systemGroupedBackground))
        } else {
          KeyStep(apiKey: coordinator.apiKey, account: coordinator.account)
        }
      }
      .onChange(of: scenePhase) { _, phase in
        if phase == .active { refresh() }
      }
    }
  }

  @ViewBuilder private var activeSession: some View {
    let status = coordinator.homeStatus(microphoneGranted: microphoneGranted)
    if status.isOn {
      Section {
        SessionControl(coordinator: coordinator, status: status)
      } footer: {
        Text(status.message).foregroundStyle(BlurtBrand.muted)
      }
    }
  }

  private func refresh() {
    microphoneGranted = AVAudioApplication.shared.recordPermission == .granted
    coordinator.apiKey.refreshStatus()
    coordinator.account.refreshStatus()
  }

  private func introduction() -> some View {
    Text("Set Up Dictation")
      .font(.largeTitle.bold())
      .accessibilityAddTraits(.isHeader)
      .multilineTextAlignment(.center)
      .frame(maxWidth: .infinity)
      .listRowBackground(Color.clear)
  }

  private func continueSection() -> some View {
    Section {
      Button {
        finished = true
      } label: {
        Text(complete ? "Done" : "Finish Later").frame(maxWidth: .infinity)
      }
      .controlSize(.large)
      .secondaryAction()
      .listRowInsets(EdgeInsets())
      .listRowBackground(Color.clear)
    }
  }
}
