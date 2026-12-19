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
  @Environment(\.dynamicTypeSize)
  private var typeSize
  /// Set by "Allow", so the sheet's disappearance isn't read as a decline.
  @State private var allowed = false

  var body: some View {
    NavigationStack {
      disclosures
        .compactForm()
        .navigationTitle(typeSize > .large ? "Privacy" : "Dictation Privacy")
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
          "Blurt uses AssemblyAI, a third-party AI service, to transcribe your speech. "
            + "The microphone may stay on between dictations. "
            + "Blurt only sends audio recorded while you dictate."
        )
      }
      Section {
        Label("Audio from your dictation", systemImage: "waveform")
        Label("Text just before the cursor", systemImage: "text.cursor")
        Label("Your recent dictations", systemImage: "clock.arrow.circlepath")
        Label("Key terms, including contact names", systemImage: "person.text.rectangle")
        Label("Writing style instructions, if you use a style", systemImage: "textformat")
      } header: {
        Text("What Blurt Sends to AssemblyAI").foregroundStyle(Color.primary)
      } footer: {
        Text("This helps AssemblyAI recognize names, continue sentences, and apply your writing style.")
          .foregroundStyle(BlurtBrand.muted)
      }
      // Wrapped to full height, so the end of what the user agrees to can't be
      // cut off at the largest text sizes (`WrappingLabelStyle`). The icons
      // share a column: their symbols differ in width, and the titles would
      // otherwise each start at a different edge.
      .labelStyle(.wrappingAligned)
      Section {
        Text("Blurt saves dictations on this device. You can delete them in the Library.")
        ExternalLink(title: "AssemblyAI Privacy Policy", destination: AIConsent.privacyPolicyURL)
      }
    }
  }
}
