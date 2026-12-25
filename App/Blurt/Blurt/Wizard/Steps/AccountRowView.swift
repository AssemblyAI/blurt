import AuthenticationServices
import BlurtAssemblyAI
import BlurtEngine
import SwiftUI

/// The account row of the AssemblyAI section: signed out, the choice between
/// the two ways in (`CredentialRows.choice` — "Use API Key…" beside a filled
/// "Sign In…"); signed in, who is and "Sign Out". The wording and the
/// inline-vs-alert split are the engine's (`AssemblyAIAccount.Status.statusText`,
/// `SignInFailure.failureReport`, `signOut()`), the same split the key sheet
/// follows: a problem a retry can fix shows under the row, only a Keychain fault
/// is an alert.
struct AccountRowView: View {
  var account: AssemblyAIAccount
  /// The section's key sheet, which "Use API Key…" opens.
  @Binding var isPresentingKeyEditor: Bool

  @Environment(\.webAuthenticationSession)
  private var webAuthenticationSession
  @State private var operation = AccountOperation()

  private var alert: (title: String, message: String)? {
    if case let .alert(title, message) = operation.failure { (title, message) } else { nil }
  }

  private var isPresentingAlert: Binding<Bool> {
    Binding(get: { alert != nil }, set: { if !$0 { operation.failure = nil } })
  }

  var body: some View {
    // A `Group` so the row and its inline error stay sibling rows of the
    // parent `Section` while sharing the alert and the teardown.
    Group {
      row
      if case .inline(let message) = operation.failure {
        // Red, no caution glyph: "retry this", not "something broke".
        Text(message)
          .foregroundStyle(.red)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .alert(alert?.title ?? "", isPresented: isPresentingAlert, presenting: alert) { _ in
      Button("OK", role: .cancel) {
        // Dismissing is the whole action: the system closes the alert.
      }
    } message: { alert in
      Text(alert.message)
    }
    // The row goes away with its window or a Settings tab switch; either ends
    // the browser session too, since nothing would be left to finish it.
    .onDisappear { operation.cancelSignIn() }
  }

  private var row: some View {
    let status = account.status.statusText
    let title = account.status == .signedOut ? CredentialRows.choiceTitle : "Account"
    return SettingRow(title: title, systemImage: "person.crop.circle", subtitle: status) {
      HStack(spacing: 12) {
        if operation.isWorking {
          ProgressView().controlSize(.small)
            .accessibilityLabel(account.status.statusText == nil ? "Signing in" : "Signing out")
        }
        if account.status != .signedOut {
          Button("Sign Out") { run(.signOut) }
            .disabled(operation.isWorking)
        } else {
          // Leading, unfilled: the alternative. Sign In stays trailing and
          // filled, where macOS puts the action it recommends.
          Button(CredentialRows.choiceKeyButtonTitle) { isPresentingKeyEditor = true }
            .disabled(operation.isWorking)
            .accessibilityIdentifier(UITestIdentifiers.apiKeyConnect)
          Button("Sign In…") { run(.signIn) }
            .buttonStyle(.borderedProminent)
            .disabled(operation.isWorking)
        }
      }
    }
    .help(status ?? CredentialRows.choiceSubtitle)
  }

  private func run(_ action: AccountOperation.Action) {
    operation.run(action, on: account) { url, scheme in
      try await webAuthenticationSession.authenticate(
        using: url,
        callback: .customScheme(scheme),
        preferredBrowserSession: .shared,
        additionalHeaderFields: [:]
      )
    }
  }
}
