import BlurtAssemblyAI
import BlurtDesign
import BlurtEngine
import SwiftUI

/// The first-run card's way in: Sign in with AssemblyAI, first and filled,
/// when this build has it (`AssemblyAIAccount.isAvailable`), and pasting a key
/// under it, checked with AssemblyAI before it is saved (`APIKeySubmission`
/// owns that rule) — either one is enough. Pasting stays a way in of its own,
/// not a fallback: a team rolling Blurt out shares one key rather than adding
/// everyone to its AssemblyAI account. Without sign-in, the field, Continue and
/// Get a free key. Then what happens to the key and the audio.
struct KeyStep: View {
  private static let signInFootnote =
    "Signing in connects Blurt to your AssemblyAI account, and new accounts come with free credits. "
    + "Blurt sends what you dictate to AssemblyAI to transcribe it, and keeps its key in this iPhone's Keychain."
  private static let keyFootnote =
    "Blurt sends what you dictate to AssemblyAI to transcribe it, using this key. "
    + "New accounts come with free credits. The key is stored in this iPhone's Keychain."

  var apiKey: APIKeyModel
  var account: AssemblyAIAccount
  @Environment(\.openURL)
  private var openURL
  @State private var draft = ""
  @State private var isChecking = false
  @State private var errorMessage: String?

  var body: some View {
    VStack(alignment: .leading, spacing: DesignTokens.Metrics.appStackGap) {
      if account.isAvailable {
        AccountButton(account: account, action: .signIn, title: "Sign in with AssemblyAI", brand: .primary)
        Text("Or paste an API key")
          .bodyFont(DesignTokens.Typography.sizeCaption)
          .foregroundStyle(BlurtBrand.muted)
      }
      SecureField("Paste your API key", text: $draft)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .submitLabel(.go)
        .onSubmit { Task { await submit() } }
        .brandInput()
      if let errorMessage {
        Text(errorMessage)
          .bodyFont(DesignTokens.Typography.sizeCaption)
          .foregroundStyle(BlurtBrand.errorOrange)
          .fixedSize(horizontal: false, vertical: true)
      }
      // Stacked, not side by side: at half the card's width the mono labels
      // wrap ("GET A / FREE KEY").
      VStack(spacing: DesignTokens.Metrics.appChipGap) {
        // Secondary beside sign-in, which is the filled one then.
        Button(isChecking ? "Checking…" : "Continue") { Task { await submit() } }
          .buttonStyle(BrandButtonStyle(role: account.isAvailable ? .secondary : .primary))
          .disabled(isChecking || draft.trimmedNonEmpty() == nil)
        // Signing in is where a new account is made, free credits and all.
        if !account.isAvailable {
          Button("Get a free key") { openURL(APIKeyStore.dashboardURL) }
            .buttonStyle(BrandButtonStyle(role: .secondary))
        }
      }
      Text(account.isAvailable ? Self.signInFootnote : Self.keyFootnote)
        .brandFootnote()
    }
  }

  private func submit() async {
    guard !isChecking else {
      return
    }
    isChecking = true
    defer { isChecking = false }
    let report = await apiKey.submit(draft).failureReport
    errorMessage = report?.inlineText
    if report == nil { draft = "" }
  }
}
