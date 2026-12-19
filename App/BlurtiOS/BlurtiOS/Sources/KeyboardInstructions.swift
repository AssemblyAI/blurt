import BlurtDesign
import SwiftUI

struct KeyboardInstructions: View {
  let added: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: DesignTokens.Metrics.appLineGap) {
      Text("1. In Settings, go to Apps › Blurt › Keyboards.")
      Text(added ? "2. Turn on Allow Full Access." : "2. Turn on Blurt, then turn on Allow Full Access.")
    }
  }
}
