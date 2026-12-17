import BlurtDesign
import SwiftUI

struct KeyboardInstructions: View {
  var body: some View {
    VStack(alignment: .leading, spacing: DesignTokens.Metrics.appLineGap) {
      Text("1. In Settings, go to Apps › Blurt › Keyboards.")
      Text("2. Turn on Blurt and Allow Full Access.")
      Text("3. In a text field, touch and hold the globe key, then choose Blurt.")
    }
  }
}
