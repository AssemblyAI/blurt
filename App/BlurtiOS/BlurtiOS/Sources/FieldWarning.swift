import BlurtDesign
import SwiftUI

struct FieldWarning: View {
  let message: String

  var body: some View {
    Label(message, systemImage: "exclamationmark.triangle.fill")
      .labelStyle(.wrapping)
      .font(.footnote)
      .foregroundStyle(.primary)
      .accessibilityLabel("Warning. \(message)")
  }
}
