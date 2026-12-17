import BlurtDesign
import BlurtiOSCore
import SwiftUI

/// "Send your voice to AssemblyAI?" — asked once, before the listening window
/// first opens (App Review 5.1.2(i)). It names the third party, says plainly
/// what goes to it, and links the privacy policy. The list is the disclosure
/// `AIConsent.version` covers: change one, change the other.
struct ConsentView: View {
  let allow: () -> Void
  /// The sheet went away without "Allow": "Not Now", or swiped down.
  let decline: () -> Void
  @Environment(\.dismiss)
  private var dismiss
  /// Set by "Allow", so the sheet's disappearance isn't read as a decline.
  @State private var allowed = false

  var body: some View {
    NavigationStack {
      disclosures
        .compactForm()
        .navigationTitle("Dictation Privacy")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) { Button("Not Now") { dismiss() } }
          ToolbarItem(placement: .confirmationAction) {
            Button("Allow") {
              allowed = true
              dismiss()
              allow()
            }
          }
        }
    }
    .onDisappear { if !allowed { decline() } }
  }

  /// What is sent, and to whom: the list `AIConsent.version` covers.
  private var disclosures: some View {
    List {
      Section {
        Text(
          "Blurt turns your voice into text with AssemblyAI, a third-party AI service. "
            + "You can record directly in the keyboard. During an app session the microphone may stay on. "
            + "Blurt sends audio only while you dictate."
        )
      }
      Section {
        Label("Your voice while you dictate", systemImage: "waveform")
        Label("The text just before your cursor", systemImage: "text.cursor")
        Label("Your recent dictations", systemImage: "clock.arrow.circlepath")
        Label("Your key terms, including contact names", systemImage: "person.text.rectangle")
      } header: {
        Text("Sent to AssemblyAI").foregroundStyle(Color.primary)
      } footer: {
        Text("The context helps AssemblyAI spell names right and continue your sentence.")
          .foregroundStyle(BlurtBrand.muted)
      }
      // Wrapped to full height, so the end of what the user agrees to can't be
      // cut off at the largest text sizes (`WrappingLabelStyle`).
      .labelStyle(.wrapping)
      Section {
        Text("Blurt saves dictation text on this iPhone. You can delete it in Library.")
        ExternalLink(title: "AssemblyAI Privacy Policy", destination: AIConsent.privacyPolicyURL)
      }
    }
  }
}
