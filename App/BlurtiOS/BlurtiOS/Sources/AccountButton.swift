import BlurtAssemblyAI
import BlurtDesign
import BlurtEngine
import SwiftUI

/// Sign in with AssemblyAI, or sign out, as one button and the line under it
/// when it fails. Signing in opens AssemblyAI's consent page in a web
/// authentication sheet (`AccountSignIn`, the Mac app's own) and hands the
/// redirect to the account, which trades it for the connection's key and saves
/// it where a pasted key goes — replacing one, so this is also how a pasted key
/// is swapped for a sign-in. Signing out ends the connection at AssemblyAI
/// first, then forgets the key here. The failure wording is the engine's
/// (`SignInFailure.failureReport`, `AssemblyAIAccount.signOut()`), shown in
/// line as the iPhone's key entry shows even a Keychain fault (`inlineText`).
struct AccountButton: View {
  enum Action {
    case signIn
    case signOut
  }

  var account: AssemblyAIAccount
  let action: Action
  let title: String
  /// A brand button on the first-run card; nil, a plain row in Settings' form.
  var brand: BrandButtonStyle.Role?
  @State private var signIn = AccountSignIn()
  /// A sign-in or sign-out in flight: the button waits for it to end.
  @State private var isWorking = false
  @State private var failure: String?

  var body: some View {
    Group {
      styled(
        Button(role: action == .signOut ? .destructive : nil, action: run) {
          Text(isWorking ? (action == .signIn ? "Signing in…" : "Signing out…") : title)
        }
        .disabled(isWorking)
      )
      if let failure {
        Text(failure)
          .bodyFont(DesignTokens.Typography.sizeCaption)
          .foregroundStyle(BlurtBrand.errorOrange)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    // Leaving the screen ends the sheet too: nothing would be left to finish it.
    .onDisappear { signIn.cancel() }
  }

  @ViewBuilder
  private func styled(_ button: some View) -> some View {
    if let brand {
      button.buttonStyle(BrandButtonStyle(role: brand))
    } else {
      button
    }
  }

  private func run() {
    isWorking = true
    failure = nil
    Task {
      switch action {
      case .signIn:
        if case .failed(let reason) = await signIn.run(account) { failure = reason.failureReport.inlineText }

      case .signOut:
        failure = await account.signOut()?.inlineText
      }
      isWorking = false
    }
  }
}
