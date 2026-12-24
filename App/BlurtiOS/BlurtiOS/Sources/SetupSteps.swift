import AVFoundation
import BlurtDesign
import BlurtiOSCore
import SwiftUI

/// The same permission rows appear on first run and in Settings.
struct SetupSteps: View {
  let consented: Bool
  let microphone: SetupProgress.MicrophoneAccess
  let keyboard: KeyboardSetup
  let allow: () -> Void
  let refresh: () -> Void
  @State private var reviewingPrivacy = false

  var complete: Bool {
    SetupProgress.complete(consented: consented, microphone: microphone, keyboard: keyboard)
  }

  var completedCount: Int {
    SetupProgress.completedSteps(consented: consented, microphone: microphone, keyboard: keyboard)
  }

  var nextStepSummary: String? {
    SetupProgress.nextStepSummary(consented: consented, microphone: microphone, keyboard: keyboard)
  }

  private var nextAction: SetupProgress.NextAction {
    SetupProgress.nextAction(consented: consented, microphone: microphone, keyboard: keyboard)
  }

  var body: some View {
    if complete {
      statusRows
    } else {
      Section {
        statusRows
        primaryPermissionAction
      } footer: {
        permissionFooter
      }
      if nextAction == .openKeyboardSettings {
        Section {
          KeyboardInstructions(keyboard: keyboard)
          setupAction("Open Settings") { SystemSettings.open() }
        } header: {
          Text(keyboard == .missing ? "Add the Blurt Keyboard" : "Allow Full Access")
            .foregroundStyle(BlurtBrand.muted)
        } footer: {
          Text("Full Access lets the keyboard connect to AssemblyAI and share dictations with the Blurt app.")
            .foregroundStyle(BlurtBrand.muted)
        }
      }
    }
  }

  @ViewBuilder private var primaryPermissionAction: some View {
    switch nextAction {
    case .reviewPrivacy:
      setupAction("Review Dictation Privacy") { reviewingPrivacy = true }
        .sheet(isPresented: $reviewingPrivacy) {
          ConsentView(allow: allow)
        }

    case .requestMicrophone:
      setupAction("Allow Microphone Access") {
        Task {
          _ = await AVAudioApplication.requestRecordPermission()
          refresh()
        }
      }

    case .openMicrophoneSettings:
      setupAction("Open Microphone Settings") { SystemSettings.open() }

    case .openKeyboardSettings, .complete:
      EmptyView()
    }
  }

  @ViewBuilder private var permissionFooter: some View {
    if !consented {
      Text("Review what Blurt sends to AssemblyAI when you dictate.")
        .foregroundStyle(BlurtBrand.muted)
    } else if microphone == .undetermined {
      Text("Blurt only listens when you tap the mic on the keyboard.")
        .foregroundStyle(BlurtBrand.muted)
    } else if microphone == .denied {
      Text("In Settings, go to Apps › Blurt and turn on Microphone.")
        .foregroundStyle(BlurtBrand.muted)
    }
  }

  private var statusRows: some View {
    Group {
      status("Connected to AssemblyAI", complete: true)
      status("Dictation Privacy", complete: consented)
      status("Microphone Access", complete: microphone.isGranted)
      status("Blurt Keyboard", complete: keyboard != .missing)
      status("Full Access", complete: keyboard == .ready)
    }
  }

  private func setupAction(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(title)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
    }
    .confirmAction()
    .tint(BlurtBrand.cta)
    .controlSize(.large)
  }

  private func status(_ title: LocalizedStringKey, complete: Bool) -> some View {
    Label {
      Text(title)
    } icon: {
      Image(systemName: complete ? "checkmark.circle.fill" : "circle")
        .foregroundStyle(complete ? BlurtBrand.accent : BlurtBrand.muted)
        .accessibilityHidden(true)
    }
    .labelStyle(.wrapping)
    .accessibilityValue(complete ? "Complete" : "Not set up")
  }
}
