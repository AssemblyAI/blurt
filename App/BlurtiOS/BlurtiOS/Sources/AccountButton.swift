import AuthenticationServices
import BlurtAssemblyAI
import BlurtDesign
import BlurtEngine
import SwiftUI

/// Sign in with AssemblyAI, or sign out, as one button and the line under it
/// when it fails. Signing in opens AssemblyAI's consent page in a web
/// authentication sheet (`webAuthenticationSession`, as on the Mac) and hands the
/// redirect to the account, which trades it for the connection's key and saves
/// it where a pasted key goes — replacing one, so this is also how a pasted key
/// is swapped for a sign-in. Signing out ends the connection at AssemblyAI
/// first, then forgets the key here. The failure wording is the engine's
/// (`SignInFailure.failureReport`, `AssemblyAIAccount.signOut()`), shown in
/// line as the iPhone's key entry shows even a Keychain fault (`inlineText`).
struct AccountButton: View {
  var account: AssemblyAIAccount
  let action: AccountOperation.Action
  let title: String
  /// Only the standalone setup button fills its row. Settings uses the native Form inset.
  var fillsRow = false
  @Environment(\.webAuthenticationSession)
  private var webAuthenticationSession
  @State private var operation = AccountOperation()
  @State private var confirming = false

  private var titleColor: Color {
    if action == .signOut {
      return BlurtBrand.destructive
    }
    return fillsRow ? BlurtBrand.ctaText : BlurtBrand.accent
  }

  var body: some View {
    Button(role: action == .signOut ? .destructive : nil) {
      if action == .signOut { confirming = true } else { run() }
    } label: {
      Text(operation.isWorking ? (action == .signIn ? "Signing in…" : "Signing out…") : title)
        .foregroundStyle(titleColor)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: fillsRow ? .center : .leading)
        .contentShape(Rectangle())
    }
    .disabled(operation.isWorking)
    .confirmationDialog("Sign out of AssemblyAI?", isPresented: $confirming, titleVisibility: .visible) {
      Button("Sign Out", role: .destructive, action: run)
    }
    .onDisappear { operation.cancelSignIn() }
    if let failure = operation.failure {
      Label(failure.inlineText, systemImage: "exclamationmark.triangle")
        .labelStyle(.wrapping)
        .font(.callout)
    }
  }

  private func run() {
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
