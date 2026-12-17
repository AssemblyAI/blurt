import SwiftUI

/// Delete only exists for stored rows. Return and Escape apply to this sheet.
struct SettingsEditorActions: View {
  let deleteID: String
  let cancelID: String
  let saveID: String
  let delete: (() -> Void)?
  let canSave: Bool
  let save: () -> Void
  @Environment(\.dismiss)
  private var dismiss

  var body: some View {
    HStack(spacing: 12) {
      if let delete {
        Button("Delete", role: .destructive) {
          delete()
          dismiss()
        }
        .accessibilityIdentifier(deleteID)
      }
      Spacer(minLength: 12)
      Button("Cancel") { dismiss() }
        .keyboardShortcut(.cancelAction)
        .accessibilityIdentifier(cancelID)
      Button("Save") {
        guard canSave else {
          return
        }
        save()
        dismiss()
      }
      .glassButtonStyleCompat(prominent: true)
      .keyboardShortcut(.defaultAction)
      .disabled(!canSave)
      .accessibilityIdentifier(saveID)
    }
  }
}
