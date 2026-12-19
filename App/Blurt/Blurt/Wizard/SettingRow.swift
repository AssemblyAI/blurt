import SwiftUI

/// A settings/setup-form row: an icon-and-title label on the leading edge, with
/// trailing content pushed to the trailing edge and vertically centered against
/// the label. A plain `HStack` (default `.center` alignment) rather than
/// `LabeledContent`, which baseline-aligns the control to the label and leaves
/// it reading slightly high. Shared so every settings/setup row stays visually
/// identical (see `APIKeyStepView`, `PermissionsStepView`, `PickerSettingRow`).
struct SettingRow<Trailing: View>: View {
  var title: String
  var systemImage: String
  /// Secondary help can wrap while the control keeps its native size.
  var subtitle: String?
  @ViewBuilder var trailing: () -> Trailing

  var body: some View {
    HStack {
      SettingLabel(title: title, systemImage: systemImage, subtitle: subtitle)
        // A user-named style can be wider than its row. Allow truncation
        // so even the longest name leaves room for its key or picker.
        .lineLimit(1)
      Spacer(minLength: 12)
      trailing()
    }
  }
}
