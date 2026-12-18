import BlurtDesign
import BlurtiOSCore
import SwiftUI

/// A static, opaque snapshot while the session is on and the app is inactive.
struct KeepOpenView: View {
  let windowMinutes: Int

  var body: some View {
    VStack(spacing: DesignTokens.Metrics.appHeroGap) {
      Wordmark()
        .accessibilityHidden(true)
      Label(KeepOpen.eyebrow, systemImage: "mic.fill")
        .font(.headline)
        .foregroundStyle(.tint)
      Text(KeepOpen.headline)
        .font(.title.bold())
      Text(KeepOpen.body(windowMinutes: windowMinutes))
        .foregroundStyle(BlurtBrand.muted)
    }
    .multilineTextAlignment(.center)
    .padding()
    .frame(maxWidth: DesignTokens.Metrics.appReadableWidth)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Color(uiColor: .systemBackground).ignoresSafeArea())
    .accessibilityAddTraits(.isModal)
  }
}
