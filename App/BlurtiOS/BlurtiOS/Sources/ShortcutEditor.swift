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
  @FocusState private var focus: Field?

  var body: some View {
    let taken = shortcut.otherKeys(in: store.shortcuts)
    let canSave =
      !phraseTooLong && !replacementTooLong && taken.count < TextShortcutStore.shortcutLimit
      && TextShortcut.canSave(trigger: shortcut.trigger, expansion: shortcut.expansion, otherKeys: taken)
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
      .draftActions(hasChanges: hasChanges, canSave: canSave) {
        if isNew { store.insertFirst(shortcut) } else { store.save(shortcut) }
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
        "Spoken phrase", text: $shortcut.trigger, prompt: Text("Personal email").foregroundColor(BlurtBrand.muted)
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
        FieldWarning(message: "Another shortcut already uses this phrase.")
      } else if !shortcut.trigger.isEmpty, TextShortcut.matchKey(for: shortcut.trigger).isEmpty {
        FieldWarning(message: "Include at least one letter or number.")
      }
    }
  }

  private func expansionSection() -> some View {
    Section {
      TextField(
        "Replacement text",
        text: $shortcut.expansion,
        prompt: Text(verbatim: "me@example.com").foregroundColor(BlurtBrand.muted),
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
