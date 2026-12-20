import BlurtAssemblyAI
import BlurtDesign
import BlurtEngine
import SwiftUI

/// Both paths use the same account and validated key entry as Settings.
struct KeyStep: View {
  var apiKey: APIKeyModel
  var account: AssemblyAIAccount
  @Environment(\.dynamicTypeSize)
  private var typeSize
  @State private var showsKeyEntry = false

  var body: some View {
    GeometryReader { geometry in
      ScrollView {
        VStack(spacing: DesignTokens.Metrics.appStackGap) {
          Spacer(minLength: DesignTokens.Metrics.appStackGap)
          Wordmark().accessibilityHidden(true)
          Text("Dictate with Blurt").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
          if apiKey.isKeyRejected {
            Text("AssemblyAI didn’t accept your API key. Reconnect to continue.")
          } else if typeSize.isAccessibilitySize {
            Text("Connect to AssemblyAI, then add the Blurt keyboard to dictate in your apps.")
              .foregroundStyle(BlurtBrand.muted)
          } else {
            features
          }
          Spacer(minLength: DesignTokens.Metrics.appStackGap)
          authentication
          Text("AssemblyAI transcribes your speech. New accounts include free credits.")
            .font(.footnote)
            .foregroundStyle(BlurtBrand.muted)
        }
        .controlSize(.large)
        .multilineTextAlignment(.center)
        .padding()
        .frame(maxWidth: DesignTokens.Metrics.appReadableWidth)
        .frame(maxWidth: .infinity, minHeight: geometry.size.height)
      }
      .clipped()
      .background(Color(uiColor: .systemGroupedBackground))
    }
    .sheet(isPresented: $showsKeyEntry) { KeyEntryView(apiKey: apiKey) }
  }

  private var features: some View {
    VStack(alignment: .leading, spacing: DesignTokens.Metrics.appSectionGap) {
      feature("keyboard", "Speak instead of typing", "Add the Blurt keyboard, then tap the green mic to dictate.")
      feature("square.and.pencil", "Take voice notes", "Search and share your notes and dictations in Library.")
      feature("book.closed", "Add names and shortcuts", "Save spellings and expand spoken phrases in Words.")
    }
    .multilineTextAlignment(.leading)
    .padding(.vertical, DesignTokens.Metrics.appSectionGap)
    .padding(.horizontal, DesignTokens.Metrics.appStackGap)
  }

  @ViewBuilder private var authentication: some View {
    if account.isAvailable {
      AccountButton(account: account, action: .signIn, title: "Sign In with AssemblyAI", fillsRow: true)
        .buttonStyle(.borderedProminent)
    }
    Button {
      showsKeyEntry = true
    } label: {
      Text("Use an API Key").frame(maxWidth: .infinity)
    }
    .secondaryAction()
    if !account.isAvailable {
      ExternalLink(title: "Get a Free API Key", destination: APIKeyStore.dashboardURL)
        .secondaryAction()
    }
  }

  private func feature(_ symbol: String, _ title: LocalizedStringKey, _ detail: LocalizedStringKey) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Metrics.appStackGap) {
      Image(systemName: symbol)
        .font(.title2)
        .foregroundStyle(.tint)
        .frame(width: DesignTokens.Metrics.glyphHit)
        .accessibilityHidden(true)
      VStack(alignment: .leading) {
        Text(title).font(.headline)
        Text(detail).font(.subheadline).foregroundStyle(BlurtBrand.muted)
      }
    }
    .fixedSize(horizontal: false, vertical: true)
    .accessibilityElement(children: .combine)
  }
}
