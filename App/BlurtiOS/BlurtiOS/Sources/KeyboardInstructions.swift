import BlurtDesign
import SwiftUI

struct KeyboardInstructions: View {
  var body: some View {
    VStack(alignment: .leading, spacing: DesignTokens.Metrics.appLineGap) {
      Text("1. Open Settings › Apps › Blurt › Keyboards.")
      Text("2. Turn on Blurt.")
      Text("3. Turn on Allow Full Access.")
      Text("Full Access lets the keyboard communicate with Blurt.")
        .font(.footnote).foregroundStyle(BlurtBrand.muted)
      Text("4. In a text field, hold the globe key and choose Blurt.")
    }
  }
}
