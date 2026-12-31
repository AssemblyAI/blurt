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
  @State private var submitTask: Task<Void, Never>?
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
      .onDisappear { submitTask?.cancel() }
      .navigationTitle(apiKey.hasAPIKey ? "Replace API Key" : "API Key")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") {
            submitTask?.cancel()
            submitTask = nil
            dismiss()
          }
        }
        ToolbarItem(placement: .confirmationAction) {
          ConfirmToolbarButton(
            isSubmitting ? "Checking…" : apiKey.hasAPIKey ? "Replace" : "Connect",
            isDisabled: key.trimmedNonEmpty() == nil || isSubmitting
          ) {
            submit()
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
        if key.trimmedNonEmpty() != nil { submit() }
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

  private func submit() {
    guard !isSubmitting else {
      return
    }
    let submittedKey = key
    isSubmitting = true
    inlineError = nil
    submitTask = Task {
      let report = await apiKey.submit(submittedKey).failureReport
      guard !Task.isCancelled else {
        return
      }
      isSubmitting = false
      submitTask = nil
      guard let report else {
        dismiss()
        return
      }
      inlineError = report.inlineText
    }
  }
}
