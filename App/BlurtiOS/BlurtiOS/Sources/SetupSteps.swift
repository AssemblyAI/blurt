import AVFoundation
import BlurtDesign
import SwiftUI

/// The same permission rows appear on first run and in Settings.
struct SetupSteps: View {
  let microphoneGranted: Bool
  let keyboardSeen: Bool
  let refresh: () -> Void

  private var denied: Bool { AVAudioApplication.shared.recordPermission == .denied }

  var body: some View {
    if microphoneGranted, keyboardSeen {
      statusRows
    } else {
      Section {
        statusRows
        if !microphoneGranted, !denied || keyboardSeen {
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
        if denied {
          Text("Microphone access is off. Turn on Microphone in Settings for Blurt to record your dictation.")
            .foregroundStyle(BlurtBrand.muted)
        }
      }
      if !keyboardSeen {
        Section {
          KeyboardInstructions()
          if microphoneGranted || denied {
            setupAction("Open Settings") { SystemSettings.open() }
          } else {
            Button("Open Settings") { SystemSettings.open() }
          }
        } header: {
          Text("Add the Blurt Keyboard").foregroundStyle(BlurtBrand.muted)
        } footer: {
          Text("The keyboard gets a checkmark the first time you use it with Full Access.")
            .foregroundStyle(BlurtBrand.muted)
        }
      }
    }
  }

  private var statusRows: some View {
    Group {
      status("Connected to AssemblyAI", complete: true)
      status("Microphone Access", complete: microphoneGranted)
      status(keyboardSeen ? "Blurt Keyboard Set Up" : "Blurt Keyboard", complete: keyboardSeen)
    }
  }

  private func setupAction(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(title).foregroundStyle(BlurtBrand.ctaText)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
    }
    .buttonStyle(.borderedProminent)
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
