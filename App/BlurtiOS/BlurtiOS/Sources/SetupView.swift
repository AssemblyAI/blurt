import BlurtDesign
import BlurtiOSCore
import SwiftUI

/// Connect first. Privacy, microphone access and keyboard setup can be finished later.
struct SetupView: View {
  var coordinator: DictationCoordinator
  @AppStorage(SetupProgress.finishedKey)
  private var finished = false
  @State private var sampleText = ""
  private var checklist = SetupChecklist()

  private var steps: SetupSteps { checklist.steps(for: coordinator) }

  var body: some View {
    NavigationStack {
      Group {
        if coordinator.connected {
          Form {
            Section { introduction() }
            if steps.complete {
              Section { steps }
              tryKeyboardSection()
            } else {
              steps
            }
            continueSection()
          }
          .compactForm()
          .scrollDismissesKeyboard(.interactively)
          .clipped()
          .background(Color(uiColor: .systemGroupedBackground))
        } else {
          KeyStep(apiKey: coordinator.apiKey, account: coordinator.account)
        }
      }
    }
  }

  init(coordinator: DictationCoordinator) {
    self.coordinator = coordinator
  }

  private func introduction() -> some View {
    VStack(spacing: DesignTokens.Metrics.appLineGap) {
      Text(steps.complete ? "You’re Ready to Dictate" : "Set Up Dictation")
        .font(.largeTitle.bold())
        .accessibilityAddTraits(.isHeader)
      if !steps.complete {
        Text("\(steps.completedCount) of \(SetupProgress.totalSteps) complete")
          .font(.subheadline)
          .foregroundStyle(BlurtBrand.muted)
      }
    }
    .multilineTextAlignment(.center)
    .frame(maxWidth: .infinity)
    .listRowBackground(Color.clear)
  }

  private func tryKeyboardSection() -> some View {
    Section {
      HStack {
        TextField("Tap here to try the Blurt keyboard", text: $sampleText, axis: .vertical)
          .textContentType(.blurtVoiceNote)
          .accessibilityLabel("Try the Blurt keyboard")
        if !sampleText.isEmpty {
          Button("Clear", systemImage: "xmark.circle.fill") { sampleText = "" }
            .labelStyle(.iconOnly)
            .foregroundStyle(BlurtBrand.muted)
            .buttonStyle(.plain)
        }
      }
    } header: {
      Text("Try It Now")
        .foregroundStyle(BlurtBrand.muted)
    } footer: {
      Text("Touch and hold the globe key, choose Blurt, then tap the green mic.")
        .foregroundStyle(BlurtBrand.muted)
    }
  }

  private func continueSection() -> some View {
    Section {
      if steps.complete {
        Button {
          finished = true
        } label: {
          Text("Done").frame(maxWidth: .infinity)
        }
        .controlSize(.large)
        .confirmAction()
        .tint(BlurtBrand.cta)
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
      } else {
        Button {
          finished = true
        } label: {
          Text("Finish Later").frame(maxWidth: .infinity)
        }
        .controlSize(.large)
        .secondaryAction()
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
      }
    }
  }
}
