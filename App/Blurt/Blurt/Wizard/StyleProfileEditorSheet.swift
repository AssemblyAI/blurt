import BlurtEngine
import SwiftUI

/// Edits a draft with the profile's original identity, including on the Add path.
struct StyleProfileEditorSheet: View {
  @State private var draft: StyleProfile
  @FocusState private var nameFocused: Bool
  let isExisting: Bool

  private var instructionUsage: Int {
    StyleProfileStore.instructionsLength(draft.instructions) * 100 / StyleProfileStore.characterLimit
  }

  var body: some View {
    SettingsEditorSheet(
      title: Text(isExisting ? "Edit Style" : "Add Style"),
      explanation: Text("Describe the tone and formatting for this style.")
    ) {
      SettingsEditorField(
        label: "Name",
        text: $draft.name,
        prompt: Text("e.g. Casual"),
        identifier: UITestIdentifiers.styleProfileName,
        clamp: StyleProfileStore.clampedName,
        input: .singleLine(focus: $nameFocused, accessibilityLabel: Text("Style name"))
      ) { EmptyView() }

      SettingsEditorField(
        label: "Instructions",
        text: $draft.instructions,
        prompt: Text("Use a casual tone, write in lowercase, and add emojis sparingly."),
        identifier: UITestIdentifiers.styleProfileInstructions,
        clamp: StyleProfileStore.clampedInstructions,
        input: .multiline(lines: 3...6)
      ) {
        usageFooter
      }
      .font(.body)

      SettingsEditorActions(
        deleteID: UITestIdentifiers.styleProfileDelete,
        cancelID: UITestIdentifiers.styleProfileCancel,
        saveID: UITestIdentifiers.styleProfileSave,
        delete: isExisting ? { StyleProfileStore().remove(id: draft.id) } : nil,
        canSave: StyleProfile.canSave(name: draft.name, instructions: draft.instructions)
      ) { StyleProfileStore().save(draft) }
    }
    .defaultFocus($nameFocused, true)
  }

  @ViewBuilder private var usageFooter: some View {
    // The limit is in UTF-8 bytes, including for emoji and non-Latin text.
    if instructionUsage >= 80 {
      Text("\(instructionUsage)% of limit used")
        .font(.caption)
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .accessibilityLabel("\(instructionUsage) percent of instruction limit used")
    }
  }

  init(profile: StyleProfile, isExisting: Bool) {
    _draft = State(initialValue: profile)
    self.isExisting = isExisting
  }
}
