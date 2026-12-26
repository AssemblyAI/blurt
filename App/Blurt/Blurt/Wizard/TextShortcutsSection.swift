import BlurtEngine
import SwiftUI

/// Spoken phrases the app replaces with saved text before pasting — say
/// "personal email", get the address (see `TextShortcutExpander`).
///
/// Shaped like System Settings › Keyboard › Text Replacements, the list users
/// already know for exactly this: a two-column table with + / − beneath it.
/// Double-click (or Return on) a row to edit it; editing happens in the sheet
/// below. The table scrolls inside a fixed height, so the pane stays the same
/// size however many shortcuts there are.
struct TextShortcutsSection: View {
  /// Bound to observe, not to write — the store owns the JSON encoding, as with
  /// `StyleProfilesSection`.
  @AppStorage(TextShortcutStore.defaultsKey)
  private var rawShortcuts = ""

  /// The shortcut the sheet is editing, or nil while it's closed.
  @State private var editing: TextShortcut?
  @State private var selection: TextShortcut.ID?

  var body: some View {
    let shortcuts = TextShortcutStore().shortcuts(decoding: rawShortcuts)
    let selected = shortcuts.first { $0.id == selection }
    let atLimit = shortcuts.count >= TextShortcutStore.shortcutLimit
    Section {
      VStack(alignment: .leading, spacing: 6) {
        table(shortcuts)
        HStack(spacing: 2) {
          Button {
            editing = TextShortcut(trigger: "", expansion: "")
          } label: {
            Image(systemName: "plus").frame(width: 20, height: 20)
          }
          .buttonStyle(.borderless)
          .disabled(atLimit)
          .help("Add shortcut")
          .accessibilityLabel("Add shortcut")
          .accessibilityIdentifier(UITestIdentifiers.textShortcutAdd)
          Button {
            if let selection { remove(selection) }
          } label: {
            Image(systemName: "minus").frame(width: 20, height: 20)
          }
          .buttonStyle(.borderless)
          .disabled(selected == nil)
          .help("Remove shortcut")
          .accessibilityLabel("Remove shortcut")
          .accessibilityIdentifier(UITestIdentifiers.textShortcutRemove)
          Spacer()
          Button("Edit…") { editing = selected }
            .disabled(selected == nil)
            .accessibilityLabel("Edit shortcut")
            .accessibilityIdentifier(UITestIdentifiers.textShortcutEdit)
        }
      }
    } header: {
      Text("Text Shortcuts")
    } footer: {
      if atLimit {
        Text("You’ve reached the limit of \(TextShortcutStore.shortcutLimit) shortcuts. Remove one to add another.")
      } else {
        Text("Say a phrase like “personal email” to insert your saved text.")
      }
    }
    .sheet(item: $editing) { shortcut in
      TextShortcutEditorSheet(shortcut: shortcut, among: shortcuts)
    }
    // However a row goes — −, Delete, or the sheet's Delete — a selection naming
    // it would leave − enabled over nothing.
    .onChange(of: rawShortcuts) { _, raw in
      let remaining = TextShortcutStore().shortcuts(decoding: raw)
      if let selection, !remaining.contains(where: { $0.id == selection }) {
        self.selection = nil
      }
    }
  }

  private func table(_ shortcuts: [TextShortcut]) -> some View {
    Table(shortcuts, selection: $selection) {
      TableColumn("Phrase", value: \.trigger)
        .width(min: 90, ideal: 135, max: 150)
      TableColumn("Replacement") { shortcut in
        Text(shortcut.expansion)
          .lineLimit(1)
          .truncationMode(.middle)
      }
      .width(min: 180, ideal: 260)
    }
    .tableStyle(.bordered(alternatesRowBackgrounds: true))
    // Keep double-click and Return alongside the visible Edit button.
    .contextMenu(forSelectionType: TextShortcut.ID.self) { ids in
      if let id = ids.first, let shortcut = shortcuts.first(where: { $0.id == id }) {
        Button("Edit…") { editing = shortcut }
        Button("Remove", role: .destructive) { remove(id) }
      }
    } primaryAction: { ids in
      if let id = ids.first { editing = shortcuts.first { $0.id == id } }
    }
    // Delete removes the selected row, as in Text Replacements.
    .onDeleteCommand { if let selection { remove(selection) } }
    .overlay {
      if shortcuts.isEmpty {
        // Plain text, not `ContentUnavailableView`: that is too tall for the
        // rows' area here, and drew its title across the column header.
        VStack(spacing: 4) {
          Text("No Text Shortcuts").font(.headline)
          Text("Click the Add button (+) to set up a phrase and its replacement.").font(.callout)
        }
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .padding(.horizontal)
        .padding(.top, 28)  // the column header, which the overlay also covers
        .accessibilityElement(children: .combine)
        .allowsHitTesting(false)
      }
    }
    .frame(height: 160)
    .accessibilityIdentifier(UITestIdentifiers.textShortcutTable)
  }

  /// No confirmation, like the sheet's Delete (see `StyleProfileEditorSheet
  /// .delete()`): a shortcut is a phrase and a line of text the user typed, and
  /// Text Replacements' − doesn't ask either.
  private func remove(_ id: TextShortcut.ID) {
    TextShortcutStore().remove(id: id)
  }
}
