import SwiftUI

/// The success bookend's glyph: a brand-green checkmark that pops in when the
/// pill collapses back to the circle on a successful paste (or command). It's the
/// mirror of the connecting circle — the pill grows out of a circle and settles
/// back into one — so it reads as "done" without the word. The word is almost
/// redundant for a paste anyway: the text is already in your field.
struct SuccessCheck: View {
  let animated: Bool
  @State private var shown = false

  var body: some View {
    Image(systemName: "checkmark")
      .font(.system(size: 13, weight: .bold))
      .foregroundStyle(BlurtBrand.greenOnDark)
      // Pop in on appear so the check reads as a confirmation rather than being
      // simply present; held steady (no pop) under Reduce Motion.
      .scaleEffect(animated && !shown ? 0.6 : 1)
      .opacity(animated && !shown ? 0 : 1)
      .onAppear {
        guard animated else {
          return
        }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) {
          shown = true
        }
      }
      .accessibilityHidden(true)
  }
}
