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
  /// Only the standalone setup button fills its row. Settings uses the native Form inset.
  var fillsRow = false
  @State private var signIn = AccountSignIn()
  /// A sign-in or sign-out in flight: the button waits for it to end.
  @State private var isWorking = false
  @State private var confirming = false
  @State private var failure: String?

  var body: some View {
    Button(role: action == .signOut ? .destructive : nil) {
      if action == .signOut { confirming = true } else { run() }
    } label: {
      Text(isWorking ? (action == .signIn ? "Signing in…" : "Signing out…") : title)
        .foregroundStyle(action == .signOut ? Color.red : (fillsRow ? BlurtBrand.ctaText : BlurtBrand.accent))
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: fillsRow ? .center : .leading)
        .contentShape(Rectangle())
    }
    .disabled(isWorking)
    .confirmationDialog("Sign Out of AssemblyAI?", isPresented: $confirming, titleVisibility: .visible) {
      Button("Sign Out", role: .destructive, action: run)
    }
    .onDisappear { signIn.cancel() }
    if let failure {
      Label(failure, systemImage: "exclamationmark.triangle")
        .font(.callout)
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
