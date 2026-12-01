import BlurtDesign
import BlurtEngine
import SwiftUI

/// Paste an AssemblyAI API key, verified against the API before it is saved
/// (`APIKeySubmission` owns that rule). Settings' way to add or replace a
/// pasted key, beside Sign in with AssemblyAI (`AccountButton`): a team
/// rolling Blurt out shares one key rather than signing everyone in.
struct KeyEntryView: View {
  var apiKey: APIKeyModel
  @Environment(\.dismiss)
  private var dismiss
  @State private var key = ""
  @State private var inlineError: String?
  @State private var isSubmitting = false

  var body: some View {
    NavigationStack {
      Form {
        Section {
          SecureField("Paste your key", text: $key)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
          if let inlineError {
            Text(inlineError).bodyFont(DesignTokens.Typography.sizeCaption).foregroundStyle(
              BlurtBrand.errorOrange
            )
          }
        } header: {
          Eyebrow("API key")
        } footer: {
          Text("Keys live at assemblyai.com/dashboard/api-keys. Stored in the Keychain on this phone.")
        }
      }
      .brandForm()
      .navigationTitle("API key")
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button(isSubmitting ? "Checking…" : "Connect") { Task { await submit() } }
            .disabled(key.trimmedNonEmpty() == nil || isSubmitting)
        }
      }
    }
  }

  private func submit() async {
    isSubmitting = true
    defer { isSubmitting = false }
    guard let report = await apiKey.submit(key).failureReport else {
      dismiss()
      return
    }
    inlineError = report.inlineText
  }
}
