import BlurtAssemblyAI
import BlurtDesign
import SwiftUI

/// Settings' nudge from a pasted key to signing in, at the top of Account while
/// a key is pasted and this build can sign in: what signing in gives (a key of
/// the account's own that renews itself), and the filled Sign in. The pasted
/// key's own rows stay under it, so keeping the key is never in question — a
/// team sharing one key has every reason to.
struct SignInNudge: View {
  var account: AssemblyAIAccount

  var body: some View {
    // Two rows, not one: at the largest text sizes a single row holding all of
    // it grows taller than the screen, and the list then jumped back to its
    // top mid-scroll.
    Group {
      VStack(alignment: .leading, spacing: DesignTokens.Metrics.appLineGap) {
        Label {
          Text("Connect your AssemblyAI account")
            .bodyFont(DesignTokens.Typography.sizeBody, bold: true)
            .foregroundStyle(BlurtBrand.text)
        } icon: {
          Image(systemName: "person.crop.circle.badge.checkmark")
            .foregroundStyle(BlurtBrand.accent)
        }
        Text("Blurt makes a key for your account and renews it on its own. It replaces the key you pasted.")
          .bodyFont(DesignTokens.Typography.sizeCaption)
          .foregroundStyle(BlurtBrand.muted)
      }
      .padding(.top, DesignTokens.Metrics.appRowPadY)
      .listRowSeparator(.hidden, edges: .bottom)
      AccountButton(account: account, action: .signIn, title: "Sign in with AssemblyAI", brand: .primary)
        .padding(.bottom, DesignTokens.Metrics.appRowPadY)
        .listRowSeparator(.hidden, edges: .top)
    }
  }
}
