import SwiftUI

/// A compact menu picker with an optional way to hear the current selection.
struct PickerSettingRow<Value: Hashable, Options: View>: View {
  var title: String
  var systemImage: String
  var accessibilityID: String
  var subtitle: String?
  /// What VoiceOver calls the pop-up, when the row's title alone doesn't say
  /// what it sets (a Sounds row is titled with its action). Defaults to the title.
  var pickerLabel: String?
  var preview: SettingsPreviewButton?
  @Binding var selection: Value
  @ViewBuilder var options: () -> Options

  var body: some View {
    SettingRow(title: title, systemImage: systemImage, subtitle: subtitle) {
      // The picker keeps its own (hidden) title so VoiceOver reads a meaningful
      // name for the pop-up button rather than an empty string.
      Picker(pickerLabel ?? title, selection: $selection, content: options)
        .labelsHidden()
        .pickerStyle(.menu)
        // A long microphone name should truncate inside the control.
        .lineLimit(1)
        .accessibilityHint(subtitle ?? "")
        .accessibilityIdentifier(accessibilityID)
      // Keep Play in the same place as the user tries different sounds.
      if let preview {
        preview.accessibilityIdentifier(UITestIdentifiers.previewButton(for: accessibilityID))
      }
    }
  }
}
