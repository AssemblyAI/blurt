package import SwiftUI
import UIKit

/// The shared wordmark image lives in the host app's bundle.
package struct Wordmark: View {
  package var body: some View {
    // swiftlint:disable:next object_literal prefer_asset_symbols - standalone shared PNG outside Assets.xcassets.
    if let image = UIImage(named: "blurt-ready-logo") {
      Image(uiImage: image)
        .renderingMode(.template)
        .resizable()
        .scaledToFit()
        .frame(height: DesignTokens.Metrics.wordmarkHeight)
        .foregroundStyle(.tint)
        .accessibilityLabel("Blurt")
    } else {
      Text("Blurt").font(.title.bold())
    }
  }

  package init() {
    // No configuration.
  }
}
