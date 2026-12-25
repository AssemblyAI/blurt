import SwiftUI

/// The editor owns validation and persistence. Dismiss only after committing.
private struct DraftActions: ViewModifier {
  let hasChanges: Bool
  let canSave: Bool
  let title: LocalizedStringKey
  let save: () -> Void
  @Environment(\.dismiss)
  private var dismiss

  func body(content: Content) -> some View {
    content.toolbar {
      ToolbarItem(placement: .cancellationAction) { DraftCancelButton(hasChanges: hasChanges) }
      ToolbarItem(placement: .confirmationAction) {
        ConfirmToolbarButton(title, isDisabled: !canSave) {
          guard canSave else {
            return
          }
          save()
          dismiss()
        }
      }
    }
  }
}

extension View {
  func draftActions(
    hasChanges: Bool, canSave: Bool, title: LocalizedStringKey = "Save", save: @escaping () -> Void
  ) -> some View {
    modifier(DraftActions(hasChanges: hasChanges, canSave: canSave, title: title, save: save))
  }
}
