import BlurtAssemblyAI
import BlurtEngine
import SwiftUI

/// The "Key Terms" section of the Settings window: a free-text
/// area where the user lists comma-separated domain words (names, jargon, product
/// names). These are sent as every dictation request's word-boost list
/// (see `KeyTermsStore` / `KeyTerms`), so the model favors those exact
/// spellings. Optional — it never gates setup; an empty list just sends no terms,
/// which omits the field.
struct KeyTermsStepView: View {
  /// Stored in UserDefaults so multiple settings windows/readers see edits live.
  ///
  /// `@AppStorage` is the **only** writer of this slot, which is why the store
  /// deliberately exposes no setter. Normalization happens on read instead —
  /// `KeyTermsStore.raw` trims, and `parse` trims and dedupes each term — so a
  /// blank field still reads back as "no terms". A normalizing setter fought the
  /// text field: it wrote a second, differently-normalized value on every
  /// keystroke, `@AppStorage` observed that as an external write and pushed the
  /// trimmed string back into the binding, so a trailing space was deleted as the
  /// user typed it and could never be entered at all.
  @AppStorage(KeyTermsStore.defaultsKey)
  private var text = ""

  var body: some View {
    Section {
      // A vertical-axis TextField grows with content up to `lineLimit`. Inside a
      // grouped Form on macOS, its plain-styled prompt renders in primary label
      // color instead of placeholder gray, so draw the placeholder explicitly
      // while empty and keep the native label for accessibility.
      TextField(
        text: $text,
        prompt: Text(""),
        axis: .vertical
      ) {
        Text("Key Terms")
      }
      .labelsHidden()
      .lineLimit(2...6)
      .font(.body)
      .disableAutocorrection(true)
      .overlay(alignment: .topLeading) {
        if text.isEmpty {
          Text("AssemblyAI, Kubernetes, Blurt")
            .font(.body)
            .foregroundStyle(Color(nsColor: .placeholderTextColor))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
      }
      .accessibilityIdentifier(UITestIdentifiers.keyTermsField)
    } header: {
      Text("Key Terms")
    } footer: {
      VStack(alignment: .leading, spacing: 4) {
        Text("Add names and terms to help Blurt spell them correctly. Separate each one with a comma.")
        if let warning = KeyTermEdit(text).warning {
          Label {
            Text(warning)
          } icon: {
            Image(systemName: "exclamationmark.triangle")
              .foregroundStyle(.orange)
          }
        }
      }
    }
  }
}
