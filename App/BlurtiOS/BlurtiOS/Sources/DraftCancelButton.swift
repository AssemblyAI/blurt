import SwiftUI

/// Keep the native Cancel action immediate until the user has something to lose.
struct DraftCancelButton: View {
  let hasChanges: Bool
  @Environment(\.dismiss)
  private var dismiss
  @State private var confirming = false

  var body: some View {
    Button("Cancel") {
      if hasChanges {
        confirming = true
      } else {
        dismiss()
      }
    }
    .confirmationDialog("Discard changes?", isPresented: $confirming, titleVisibility: .visible) {
      Button("Discard Changes", role: .destructive) { dismiss() }
      Button("Keep Editing", role: .cancel) { confirming = false }
    }
  }
}
