import BlurtDesign
import BlurtEngine
import BlurtiOSCore
import SwiftUI

/// Name plus instructions, with the same caps the Mac's editor enforces: 24
/// characters of name, and instructions checked against the bytes the API's
/// instruction cap leaves once the base cleanup text has taken its share. A
/// new style can start from a preset, which fills both fields to edit.
struct StyleEditor: View {
  let profile: StyleProfile?
  let store: StyleProfileStore
  @Environment(\.dismiss)
  private var dismiss
  @State private var confirmsDeletion = false
  @State private var pendingPreset: StylePreset?
  let replacement: String?
  @State private var name: String
  @State private var instructions: String

  private var hasChanges: Bool {
    name != (profile?.name ?? "") || instructions != (profile?.instructions ?? "")
  }

  private var canSave: Bool {
    instructionsUsed <= StyleProfileStore.characterLimit && name.count <= StyleProfileStore.nameLimit
      && StyleProfile.canSave(name: name, instructions: instructions)
  }
  private var instructionsUsed: Int { StyleProfileStore.instructionsLength(instructions) }

  var body: some View {
    NavigationStack {
      Form {
        if profile == nil {
          presetsSection
        }
        Section {
          TextField("Style name", text: $name, prompt: Text("e.g. Casual").foregroundColor(BlurtBrand.muted))
            .accessibilityLabel("Style name")
          if name.count > StyleProfileStore.nameLimit {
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
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { DraftCancelButton(hasChanges: hasChanges) }
        ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.confirmAction().disabled(!canSave) }
      }
    }
  }

  /// A new style can start from a preset, which fills both fields to edit.
  private var presetsSection: some View {
    Section {
      Menu {
        ForEach(StylePreset.allCases) { preset in
          Button(preset.name, systemImage: preset.symbol) {
            if name.isEmpty, instructions.isEmpty {
              apply(preset)
            } else if name != preset.name || instructions != preset.instructions {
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
        text: $instructions,
        prompt: Text("e.g. Write in short sentences.").foregroundColor(BlurtBrand.muted),
        axis: .vertical
      )
      .accessibilityLabel("Instructions")
      .lineLimit(3...)  // literal-ok: the editor's rows
      if instructionsUsed > StyleProfileStore.characterLimit {
        let extra = instructions.count - StyleProfileStore.clampedInstructions(instructions).count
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
    _name = State(initialValue: profile?.name ?? "")
    _instructions = State(initialValue: profile?.instructions ?? "")
  }

  private func apply(_ preset: StylePreset) {
    name = preset.name
    instructions = preset.instructions
  }

  private func save() {
    guard canSave else {
      return
    }
    if var edited = profile {
      edited.name = name
      edited.instructions = instructions
      store.save(edited)
    } else {
      let created = StyleProfile(name: name, instructions: instructions)
      store.save(created)
      store.activate(created)
    }
    dismiss()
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
