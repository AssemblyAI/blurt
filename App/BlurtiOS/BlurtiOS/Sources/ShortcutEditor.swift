import BlurtDesign
import BlurtEngine
import SwiftUI

struct ShortcutEditor: View {
  private enum Field { case trigger, expansion }

  @State private var shortcut: TextShortcut
  private let original: TextShortcut
  private var hasChanges: Bool { shortcut != original }
  private var phraseTooLong: Bool { shortcut.trigger.count > TextShortcutStore.triggerLimit }
  private var replacementTooLong: Bool { shortcut.expansion.count > TextShortcutStore.expansionLimit }
  let store: TextShortcutStore
  let isNew: Bool
  @Environment(\.dismiss)
  private var dismiss
  @FocusState private var focus: Field?

  var body: some View {
    let others = store.shortcuts.filter { $0.id != shortcut.id }
    let taken = Set(others.map { TextShortcut.matchKey(for: $0.trigger) })
    let canSave = TextShortcut.canSave(trigger: shortcut.trigger, expansion: shortcut.expansion, otherKeys: taken)
    NavigationStack {
      Form {
        triggerSection(taken: taken)
        expansionSection()
      }
      .textInputAutocapitalization(.never)
      .autocorrectionDisabled()
      .compactForm()
      .interactiveDismissDisabled(hasChanges)
      .navigationTitle(isNew ? "New Shortcut" : "Edit Shortcut")
      .navigationBarTitleDisplayMode(.inline)
      .onAppear { focus = .trigger }
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { DraftCancelButton(hasChanges: hasChanges) }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") {
            if isNew { store.insertFirst(shortcut) } else { store.save(shortcut) }
            dismiss()
          }
          .confirmAction()
          .disabled(!canSave || phraseTooLong || replacementTooLong || others.count >= TextShortcutStore.shortcutLimit)
        }
      }
    }
  }

  init(shortcut: TextShortcut, store: TextShortcutStore, isNew: Bool) {
    _shortcut = State(initialValue: shortcut)
    original = shortcut
    self.store = store
    self.isNew = isNew
  }

  private func triggerSection(taken: Set<String>) -> some View {
    Section {
      TextField(
        "Spoken phrase", text: $shortcut.trigger, prompt: Text("e.g. My email").foregroundColor(BlurtBrand.muted)
      )
      .accessibilityLabel("Spoken phrase")
      .submitLabel(.next)
      .focused($focus, equals: .trigger)
      .onSubmit { focus = .expansion }
    } header: {
      Text("When I Say").foregroundStyle(Color.primary)
    } footer: {
      if phraseTooLong {
        FieldWarning(message: "Shorten the phrase to \(TextShortcutStore.triggerLimit) characters or fewer.")
      } else if TextShortcut.isTaken(shortcut.trigger, by: taken) {
        FieldWarning(message: "This phrase is already in use.")
      } else if !shortcut.trigger.isEmpty, TextShortcut.matchKey(for: shortcut.trigger).isEmpty {
        FieldWarning(message: "Include a letter or number.")
      }
    }
  }

  private func expansionSection() -> some View {
    Section {
      TextField(
        "Replacement text",
        text: $shortcut.expansion,
        prompt: Text(verbatim: "e.g. me@example.com").foregroundColor(BlurtBrand.muted),
        axis: .vertical
      )
      .accessibilityLabel("Replacement text")
      .lineLimit(3...)
      .focused($focus, equals: .expansion)
    } header: {
      Text("Insert").foregroundStyle(Color.primary)
    } footer: {
      if replacementTooLong {
        FieldWarning(message: "Shorten the text to \(TextShortcutStore.expansionLimit) characters or fewer.")
      }
    }
  }
}
