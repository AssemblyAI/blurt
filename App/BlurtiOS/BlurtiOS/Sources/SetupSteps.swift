import AVFoundation
import BlurtDesign
import BlurtiOSCore
import SwiftUI

/// The same permission rows appear on first run and in Settings.
struct SetupSteps: View {
  let consented: Bool
  let microphoneGranted: Bool
  let keyboard: KeyboardSetup
  let allow: () -> Void
  let refresh: () -> Void
  @State private var reviewingPrivacy = false

  var complete: Bool {
    SetupProgress.complete(consented: consented, microphoneGranted: microphoneGranted, keyboard: keyboard)
  }

  var nextKeyboardStep: String? {
    consented && microphoneGranted ? keyboard.instructions.first : nil
  }

  private var denied: Bool { AVAudioApplication.shared.recordPermission == .denied }

  var body: some View {
    if complete {
      statusRows
    } else {
      Section {
        statusRows
        if !consented {
          setupAction("Review Dictation Privacy") { reviewingPrivacy = true }
            .sheet(isPresented: $reviewingPrivacy) {
              ConsentView(allow: allow)
            }
        } else if !microphoneGranted, !denied || keyboard == .ready {
          setupAction(denied ? "Open Microphone Settings" : "Allow Microphone Access") {
            if denied {
              SystemSettings.open()
            } else {
              Task {
                _ = await AVAudioApplication.requestRecordPermission()
                refresh()
              }
            }
          }
        }
      } footer: {
        if !consented {
          Text("Review what Blurt sends to AssemblyAI when you dictate.")
            .foregroundStyle(BlurtBrand.muted)
        } else if denied {
          Text("In Settings, go to Apps › Blurt and turn on Microphone.")
            .foregroundStyle(BlurtBrand.muted)
        }
      }
      if consented, keyboard != .ready {
        Section {
          KeyboardInstructions(keyboard: keyboard)
          if microphoneGranted || denied {
            setupAction("Open Settings") { SystemSettings.open() }
          } else {
            Button("Open Settings") { SystemSettings.open() }
          }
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

  private var statusRows: some View {
    Group {
      status("Connected to AssemblyAI", complete: true)
      status("Dictation Privacy", complete: consented)
      status("Microphone Access", complete: microphoneGranted)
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
