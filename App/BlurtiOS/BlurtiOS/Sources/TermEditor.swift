import AssemblyAI
import BlurtAssemblyAI
import BlurtDesign
import BlurtiOSCore
import SwiftUI

struct TermEditor: View {
  let store: SharedStore
  @State private var draft = ""
  @FocusState private var focused: Bool

  var body: some View {
    let edit = KeyTermEdit(draft, existing: store.keyTerms)
    let hasChanges = !edit.additions.isEmpty
    NavigationStack {
      Form {
        Section {
          draftField()
        } footer: {
          instructions(edit)
        }
      }
      .compactForm()
      .draftSheet(hasChanges: hasChanges)
      .navigationTitle("Add Key Terms")
      .navigationBarTitleDisplayMode(.inline)
      .onAppear { focused = true }
      .draftActions(hasChanges: hasChanges, canSave: hasChanges && !edit.overLimit, title: "Add") {
        store.keyTerms = edit.applying(to: store.keyTerms)
      }
    }
  }

  @ViewBuilder
  private func instructions(_ edit: KeyTermEdit) -> some View {
    if edit.overLimit {
      FieldWarning(message: "You can save up to \(KeyTerms.termCap) terms.")
    } else if edit.alreadyAdded {
      FieldWarning(message: "Already in your list.")
    } else if let warning = edit.warning {
      FieldWarning(message: warning)
    } else {
      Text("Separate names and terms with commas.").foregroundStyle(BlurtBrand.muted)
    }
  }

  private func draftField() -> some View {
    TextField(
      "Name or term",
      text: $draft,
      prompt: Text("Name or term").foregroundColor(BlurtBrand.muted),
      axis: .vertical
    )
    .draftLines(minimum: 1)
    .textContentType(.name)
    .textInputAutocapitalization(.never)
    .autocorrectionDisabled()
    .focused($focused)
    .onChange(of: draft) { old, new in
      let kept = KeyTermEdit.undoingPeriodShortcut(from: old, to: new)
      if kept != new { draft = kept }
    }
  }
}
