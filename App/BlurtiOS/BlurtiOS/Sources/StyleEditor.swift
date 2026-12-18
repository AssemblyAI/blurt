import BlurtDesign
import BlurtEngine
import BlurtiOSCore
import SwiftUI

/// The Mac clamps fields while typing. Here the draft retains a long paste
/// until the user shortens it to fit the same limits.
struct StyleEditor: View {
  let profile: StyleProfile?
  let store: StyleProfileStore
  @Environment(\.dismiss)
  private var dismiss
  @State private var confirmsDeletion = false
  @State private var pendingPreset: StylePreset?
  let replacement: String?
  @State private var draft: StyleProfile

  private var hasChanges: Bool {
    if let profile {
      return draft != profile
    }
    return !draft.name.isEmpty || !draft.instructions.isEmpty
  }

  private var canSave: Bool {
    instructionsUsed <= StyleProfileStore.characterLimit && draft.name.count <= StyleProfileStore.nameLimit
      && StyleProfile.canSave(name: draft.name, instructions: draft.instructions)
  }
  private var instructionsUsed: Int { StyleProfileStore.instructionsLength(draft.instructions) }

  var body: some View {
    NavigationStack {
      Form {
        if profile == nil {
          presetsSection
        }
        Section {
          TextField("Style name", text: $draft.name, prompt: Text("e.g. Casual").foregroundColor(BlurtBrand.muted))
            .accessibilityLabel("Style name")
          if draft.name.count > StyleProfileStore.nameLimit {
            FieldWarning(message: "Use up to \(StyleProfileStore.nameLimit) characters.")
          }
        } header: {
          Text("Name").foregroundStyle(Color.primary)
        }
        instructionsSection
        if profile != nil {
          deleteSection()
        }
      }
      .compactForm()
      .interactiveDismissDisabled(hasChanges)
      .navigationTitle(profile == nil ? "New Style" : "Edit Style")
      .navigationBarTitleDisplayMode(.inline)
      .draftActions(hasChanges: hasChanges, canSave: canSave) {
        store.save(draft)
        if profile == nil { store.activate(draft) }
      }
    }
  }

  /// A new style can start from a preset, which fills both fields to edit.
  private var presetsSection: some View {
    Section {
      Menu {
        ForEach(StylePreset.allCases) { preset in
          Button(preset.name, systemImage: preset.symbol) {
            if draft.name.isEmpty, draft.instructions.isEmpty {
              apply(preset)
            } else if draft.name != preset.name || draft.instructions != preset.instructions {
              pendingPreset = preset
            }
          }
        }
      } label: {
        Label("Use a Preset", systemImage: "text.badge.plus")
          .frame(maxWidth: .infinity, alignment: .leading)
          .contentShape(Rectangle())
      }
      .alert(
        "Replace Draft?",
        isPresented: Binding(
          get: { pendingPreset != nil },
          set: { if !$0 { pendingPreset = nil } }
        ),
        presenting: pendingPreset
      ) { preset in
        Button("Replace", role: .destructive) { apply(preset) }
        Button("Cancel", role: .cancel) { pendingPreset = nil }
      } message: { preset in
        Text("The \(preset.name) preset will replace the name and instructions you entered.")
      }
    }
  }

  /// Preserve every byte of a paste while the user corrects it.
  private var instructionsSection: some View {
    Section {
      TextField(
        "Instructions",
        text: $draft.instructions,
        prompt: Text("e.g. Write in short sentences.").foregroundColor(BlurtBrand.muted),
        axis: .vertical
      )
      .accessibilityLabel("Instructions")
      .lineLimit(3...)  // literal-ok: the editor's rows
      if instructionsUsed > StyleProfileStore.characterLimit {
        let extra = draft.instructions.count - StyleProfileStore.clampedInstructions(draft.instructions).count
        FieldWarning(
          message: extra == 1
            ? "Remove the last character or shorten your instructions."
            : "Remove the last \(extra) characters or shorten your instructions."
        )
      }
    } header: {
      Text("Instructions").foregroundStyle(Color.primary)
    } footer: {
      if profile == nil {
        Text("Saving makes this your active style.").foregroundStyle(BlurtBrand.muted)
      }
    }
  }

  init(profile: StyleProfile?, store: StyleProfileStore, replacement: String? = nil) {
    self.replacement = replacement
    self.profile = profile
    self.store = store
    _draft = State(initialValue: profile ?? StyleProfile(name: "", instructions: ""))
  }

  private func apply(_ preset: StylePreset) {
    draft.name = preset.name
    draft.instructions = preset.instructions
  }

  private func deleteSection() -> some View {
    Section {
      if let profile {
        Button("Delete Style", role: .destructive) { confirmsDeletion = true }
          .confirmationDialog("Delete “\(profile.name)”?", isPresented: $confirmsDeletion, titleVisibility: .visible) {
            Button("Delete Style", role: .destructive) {
              store.remove(id: profile.id)
              dismiss()
            }
            Button("Cancel", role: .cancel) { confirmsDeletion = false }
          } message: {
            if let replacement { Text("Blurt will use \(replacement) for your next dictation.") }
          }
      }
    }
  }
}
