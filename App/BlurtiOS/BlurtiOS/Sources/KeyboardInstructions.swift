import BlurtDesign
import BlurtiOSCore
import SwiftUI

struct KeyboardInstructions: View {
  let keyboard: KeyboardSetup

  var body: some View {
    VStack(alignment: .leading, spacing: DesignTokens.Metrics.appLineGap) {
      let steps = keyboard.instructions
      if keyboard == .missing {
        Text("If Settings opens to Blurt, go back to the main Settings screen.")
        ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
          HStack(alignment: .firstTextBaseline) {
            Text("\(index + 1).")
            Text(step)
          }
          .accessibilityElement(children: .combine)
        }
      } else if let step = steps.first {
        Text(step)
      }
    }
  }
}
