import BlurtDesign
import BlurtiOSCore
import SwiftUI

/// Connect first. Privacy, microphone access and keyboard setup can be finished later.
struct SetupView: View {
  var coordinator: DictationCoordinator
  @Environment(\.scenePhase)
  private var scenePhase
  @AppStorage(SetupProgress.finishedKey)
  private var finished = false
  private var checklist = SetupChecklist()

  private var steps: SetupSteps { checklist.steps(for: coordinator) }

  var body: some View {
    NavigationStack {
      Group {
        if coordinator.connected {
          Form {
            Section { introduction() }
            activeSession
            steps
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
        if phase == .active { checklist.refresh(coordinator) }
      }
    }
  }

  @ViewBuilder private var activeSession: some View {
    let status = coordinator.homeStatus(microphoneGranted: checklist.microphoneGranted)
    if status.isOn {
      Section {
        SessionControl(coordinator: coordinator, status: status)
      } footer: {
        Text(status.message).foregroundStyle(BlurtBrand.muted)
      }
    }
  }

  init(coordinator: DictationCoordinator) {
    self.coordinator = coordinator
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
        Text(steps.complete ? "Done" : "Finish Later").frame(maxWidth: .infinity)
      }
      .controlSize(.large)
      .secondaryAction()
      .listRowInsets(EdgeInsets())
      .listRowBackground(Color.clear)
    } footer: {
      if steps.complete {
        Text("Tap a text field, touch and hold the globe key, then choose Blurt.")
          .foregroundStyle(BlurtBrand.muted)
      }
    }
  }
}
