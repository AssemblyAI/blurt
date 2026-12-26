import BlurtEngine
import SwiftUI

struct TextShortcutEditorSheet: View {
  @State private var draft: TextShortcut
  @FocusState private var triggerFocused: Bool
  private let isExisting: Bool
  /// Taken once when the sheet opens, avoiding a decode on each keystroke.
  private let otherKeys: Set<String>

  var body: some View {
    SettingsEditorSheet(
      title: Text(isExisting ? "Edit Text Shortcut" : "Add Text Shortcut"),
      explanation: Text("When you say the phrase, Blurt inserts the replacement text.")
    ) {
      SettingsEditorField(
        label: "Phrase",
        text: $draft.trigger,
        prompt: Text("Personal email"),
        identifier: UITestIdentifiers.textShortcutTrigger,
        clamp: TextShortcutStore.clampedTrigger,
        input: .singleLine(focus: $triggerFocused, accessibilityLabel: Text("Phrase"))
      ) {
        if TextShortcut.isTaken(draft.trigger, by: otherKeys) {
          Text("Another shortcut already uses this phrase.")
            .font(.caption)
            .foregroundStyle(.red)
        }
      }

      SettingsEditorField(
        label: "Replacement",
        text: $draft.expansion,
        prompt: Text(verbatim: "me@example.com"),
        identifier: UITestIdentifiers.textShortcutExpansion,
        clamp: TextShortcutStore.clampedExpansion,
        input: .multiline(lines: 1...6)
      ) { EmptyView() }

      SettingsEditorActions(
        deleteID: UITestIdentifiers.textShortcutDelete,
        cancelID: UITestIdentifiers.textShortcutCancel,
        saveID: UITestIdentifiers.textShortcutSave,
        delete: isExisting ? { TextShortcutStore().remove(id: draft.id) } : nil,
        canSave: TextShortcut.canSave(trigger: draft.trigger, expansion: draft.expansion, otherKeys: otherKeys)
      ) { TextShortcutStore().save(draft) }
    }
    .defaultFocus($triggerFocused, true)
  }

  init(shortcut: TextShortcut, among shortcuts: [TextShortcut]) {
    _draft = State(initialValue: shortcut)
    isExisting = shortcuts.contains { $0.id == shortcut.id }
    otherKeys = shortcut.otherKeys(in: shortcuts)
  }
}
