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
  @FocusState private var isKeyFocused: Bool

  var body: some View {
    NavigationStack {
      Form {
        keySection
        ExternalLink(title: "Get a Free API Key", destination: APIKeyStore.dashboardURL)
          .secondaryAction()
          .controlSize(.large)
          .frame(maxWidth: .infinity)
          .listRowBackground(Color.clear)
      }
      .compactForm()
      .onAppear { isKeyFocused = true }
      .navigationTitle(apiKey.hasAPIKey ? "Replace API Key" : "API Key")
      .navigationBarTitleDisplayMode(.inline)
      .interactiveDismissDisabled(isSubmitting)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(isSubmitting) }
        ToolbarItem(placement: .confirmationAction) {
          ConfirmToolbarButton(
            isSubmitting ? "Checking…" : apiKey.hasAPIKey ? "Replace" : "Connect",
            isDisabled: key.trimmedNonEmpty() == nil || isSubmitting
          ) {
            Task { await submit() }
          }
        }
      }
    }
  }

  private var keySection: some View {
    Section {
      SecureField(
        "AssemblyAI API key", text: $key, prompt: Text("Paste your API key").foregroundColor(BlurtBrand.muted)
      )
      .focused($isKeyFocused)
      .autocorrectionDisabled()
      .textInputAutocapitalization(.never)
      .submitLabel(.go)
      .onSubmit {
        if key.trimmedNonEmpty() != nil { Task { await submit() } }
      }
      .disabled(isSubmitting)
      .onChange(of: key) { inlineError = nil }
      if let inlineError {
        FieldWarning(message: inlineError)
      }
    } footer: {
      Text(
        apiKey.hasAPIKey
          ? "After AssemblyAI verifies your new key, Blurt replaces the current key in your keychain."
          : "Blurt verifies your key with AssemblyAI and saves it in your keychain."
      )
      .foregroundStyle(BlurtBrand.muted)
    }
  }

  private func submit() async {
    guard !isSubmitting else {
      return
    }
    isSubmitting = true
    inlineError = nil
    defer { isSubmitting = false }
    guard let report = await apiKey.submit(key).failureReport else {
      dismiss()
      return
    }
    inlineError = report.inlineText
  }
}
