import BlurtDesign
import BlurtEngine
import BlurtiOSCore
import SwiftUI

/// Use a single list so Edit and swipe-to-delete work in both sections.
struct WordsView: View {
  var coordinator: DictationCoordinator
  let showSettings: () -> Void
  @AppStorage private var raw: String
  @AppStorage private var termsRaw: String
  @State private var addingTerms = false
  @State private var editing: TextShortcut?
  @State private var mode = EditMode.inactive
  private let store: TextShortcutStore

  var body: some View {
    let terms = KeyTermList.parse(termsRaw)
    let shortcuts = store.shortcuts(decoding: raw)
    NavigationStack {
      List {
        KeyTermsSection(store: coordinator.store, contactNames: coordinator.lexiconNameCount, terms: terms) {
          addingTerms = true
        }
        shortcutSection(shortcuts)
      }
      .tabContentMargins()
      .navigationTitle("Words")
      .navigationBarTitleDisplayMode(.large)
      .toolbar {
        if !terms.isEmpty || !shortcuts.isEmpty {
          ToolbarItem(placement: .topBarLeading) { EditButton() }
        }
        if !terms.isEmpty, !mode.isEditing {
          ToolbarItem(placement: .topBarTrailing) { KeyTermsSection.shareLink(for: terms) }
        }
        ToolbarItem(placement: .topBarTrailing) { SettingsButton(action: showSettings) }
      }
      .environment(\.editMode, $mode)
      .onChange(of: terms.isEmpty && shortcuts.isEmpty) { _, empty in
        if empty { mode = .inactive }
      }
      // A list row can be recreated when the keyboard opens a link. Keep
      // both drafts on the list so the editor survives that transition.
      .sheet(isPresented: $addingTerms) { TermEditor(store: coordinator.store) }
      .sheet(item: $editing) { shortcut in
        ShortcutEditor(shortcut: shortcut, store: store, isNew: !shortcuts.contains(shortcut))
      }
    }
  }

  init(coordinator: DictationCoordinator, showSettings: @escaping () -> Void) {
    self.coordinator = coordinator
    self.showSettings = showSettings
    store = TextShortcutStore(defaults: coordinator.defaults)
    _raw = AppStorage(wrappedValue: "", TextShortcutStore.defaultsKey, store: coordinator.defaults)
    _termsRaw = unsafe AppStorage(wrappedValue: "", SharedStore.keyTermsKey, store: coordinator.store.defaults)
  }

  private func shortcutSection(_ shortcuts: [TextShortcut]) -> some View {
    Section {
      ForEach(shortcuts) { shortcut in
        Button {
          editing = shortcut
        } label: {
          VStack(alignment: .leading) {
            Text(shortcut.trigger).font(.headline).foregroundStyle(Color.primary)
            Text(shortcut.expansion)
              .font(.subheadline)
              .lineLimit(2)
              .foregroundStyle(BlurtBrand.muted)
              .fixedSize(horizontal: false, vertical: true)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Edit shortcut")
      }
      .onDelete { offsets in
        for index in offsets { store.remove(id: shortcuts[index].id) }
      }
      Button("Add Shortcut", systemImage: "plus") {
        editing = TextShortcut(trigger: "", expansion: "")
      }
      .labelStyle(.wrapping)
      .disabled(mode.isEditing || shortcuts.count >= TextShortcutStore.shortcutLimit)
    } header: {
      Text("Text Shortcuts").foregroundStyle(Color.primary)
    } footer: {
      if shortcuts.isEmpty {
        Text("Say a phrase to insert saved text. Your shortcuts stay on this device.")
          .foregroundStyle(BlurtBrand.muted)
      }
    }
  }
}
