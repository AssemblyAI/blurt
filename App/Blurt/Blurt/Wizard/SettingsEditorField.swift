import SwiftUI

/// A visible label survives the first keystroke. Clamp edits with the same
/// function as the store, including pastes that cross the field's limit.
struct SettingsEditorField<Footer: View>: View {
  enum Input {
    case singleLine(focus: FocusState<Bool>.Binding, accessibilityLabel: Text)
    case multiline(lines: ClosedRange<Int>)
  }

  let label: LocalizedStringKey
  @Binding var text: String
  let prompt: Text
  let identifier: String
  let clamp: (String) -> String
  let input: Input
  @ViewBuilder var footer: Footer

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(label).font(.subheadline.weight(.semibold))
      Group {
        switch input {
        case let .singleLine(focus, accessibilityLabel):
          TextField("", text: $text, prompt: prompt)
            .lineLimit(1)
            .focused(focus)
            .accessibilityLabel(accessibilityLabel)

        case .multiline(let lines):
          TextField(text: $text, prompt: prompt, axis: .vertical) { Text(label) }
            .labelsHidden()
            .lineLimit(lines)
            // A hidden label doesn't reach a vertical field's accessibility
            // element: VoiceOver read only the placeholder.
            .accessibilityLabel(Text(label))
        }
      }
      .disableAutocorrection(true)
      .accessibilityIdentifier(identifier)
      .onChange(of: text) {
        let clamped = clamp(text)
        if clamped != text { text = clamped }
      }
      footer
    }
  }
}
