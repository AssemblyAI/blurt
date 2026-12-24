import BlurtDesign

#if DEBUG
  import SwiftUI
  import UIKit

  /// `-BlurtProbeField light|dark`: a bare text field that takes the system
  /// keyboard on launch, so the `BlurtiOSProbe` UI test can read that
  /// keyboard's geometry off this simulator — the numbers
  /// `Design/apple-geometry-glass-402.json` records and the `key/*` tokens are pinned
  /// to (`scripts/apple-geometry.sh`, DESIGN.md › Apple's geometry). Debug
  /// builds only; the keyboard itself never runs here.
  struct KeyboardProbeView: View {
    let dark: Bool
    /// A single prefilled field, or a fresh field per prefix for a batch of typing samples.
    var prefixes = [""]
    @State private var sample = 0
    /// `-BlurtProbeSentences`: the field capitalizes sentences, as Messages
    /// does, so a flow can watch the keys' case; the geometry probes keep the
    /// field's default of none, so Apple's keys are read at rest.
    var sentences = false
    /// `-BlurtProbeMultiline`: use a `UITextView` so Return inserts newlines.
    var multiline = false

    var body: some View {
      VStack {
        Group {
          if multiline {
            ProbeTextView(dark: dark, text: prefixes[sample], sentences: sentences)
              .frame(height: DesignTokens.Metrics.keyMinWidth * 2)  // literal-ok: multiline probe box
          } else {
            ProbeField(dark: dark, text: prefixes[sample], sentences: sentences)
              .frame(height: DesignTokens.Metrics.keyMinWidth)
          }
        }
        .id(sample)
        .padding()
        if sample + 1 < prefixes.count {
          Button("Next sample") { sample += 1 }
            .accessibilityIdentifier("probe-next")
        }
        if CommandLine.arguments.contains("-BlurtProbeTraits") {
          ProbeTraits()
        }
        // Puts the keyboard away without leaving the field, so a flow can
        // bring it back into the same host and see what a re-appearance
        // in a living extension keeps or loses.
        Button("Dismiss keyboard") {
          UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
        .accessibilityIdentifier("probe-dismiss")
        .foregroundStyle(dark ? Color.white : Color.black)
        Spacer(minLength: 0)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      // The host shows through the keyboard's rounded corners.
      .background { (dark ? Color.black : Color.white).ignoresSafeArea() }
    }

    /// `-BlurtProbeField light|dark`: the face the field asks for, so the Blurt
    /// keyboard comes up that way for a capture of the real extension
    /// (`scripts/ios-keyboard-shot.sh`, `scripts/ios-keyboard-flows.sh`).
    static func parse(_ arguments: [String]) -> Self? {
      guard let flag = arguments.firstIndex(of: "-BlurtProbeField") else {
        return nil
      }
      let face = arguments.count > flag + 1 ? arguments[flag + 1] : "light"
      guard face == "light" || face == "dark" else {
        return nil
      }
      var initialTexts = [""]
      if let textFlag = arguments.firstIndex(of: "-BlurtProbeText"), arguments.count > textFlag + 1 {
        initialTexts = [arguments[textFlag + 1]]
      } else if let batch = arguments.firstIndex(of: "-BlurtProbePrefixes"), arguments.count > batch + 1 {
        // XCTest splits launch arguments at newlines. Keep empty prefixes for standalone words.
        initialTexts = arguments[batch + 1].components(separatedBy: "|")
      }
      return Self(
        dark: face == "dark",
        prefixes: initialTexts,
        sentences: arguments.contains("-BlurtProbeSentences"),
        multiline: arguments.contains("-BlurtProbeMultiline")
      )
    }
  }
#endif
