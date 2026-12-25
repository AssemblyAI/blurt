import BlurtDesign
import SwiftUI

/// Toolbar confirmation button that explicitly sets the label foreground so
/// Liquid Glass `.confirmationAction` does not draw low-contrast white text on
/// dark-mode `#32C875` green.
struct ConfirmToolbarButton: View {
  let title: LocalizedStringKey
  let isDisabled: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Text(title)
        .foregroundStyle(isDisabled ? Color.secondary : BlurtBrand.ctaText)
    }
    .buttonStyle(.borderedProminent)
    .tint(BlurtBrand.cta)
    .disabled(isDisabled)
  }

  init(_ title: LocalizedStringKey, isDisabled: Bool = false, action: @escaping () -> Void) {
    self.title = title
    self.isDisabled = isDisabled
    self.action = action
  }
}
