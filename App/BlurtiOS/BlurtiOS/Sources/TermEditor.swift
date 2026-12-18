import AssemblyAI
import BlurtDesign
import BlurtEngine
import BlurtiOSCore
import SwiftUI

struct TermEditor: View {
  let store: SharedStore
  @State private var draft = ""
  @FocusState private var focused: Bool

  var body: some View {
    let terms = store.keyTerms
    let updated = KeyTermList.appending(draft, to: terms)
    let full = updated.count > KeyTerms.termCap
    let hasChanges = terms != updated
    NavigationStack {
      Form {
        Section {
          draftField()
        } footer: {
          instructions(full: full, unchanged: !hasChanges)
        }
      }
      .compactForm()
      .interactiveDismissDisabled(hasChanges)
      .navigationTitle("Add Key Terms")
      .navigationBarTitleDisplayMode(.inline)
      .onAppear { focused = true }
      .draftActions(hasChanges: hasChanges, canSave: hasChanges && !full, title: "Add") {
        store.keyTerms = KeyTermList.appending(draft, to: store.keyTerms, maxCount: KeyTerms.termCap)
      }
    }
  }

  @ViewBuilder
  private func instructions(full: Bool, unchanged: Bool) -> some View {
    if full {
      FieldWarning(message: "You can save up to \(KeyTerms.termCap) terms.")
    } else if !KeyTermList.parse(draft).isEmpty, unchanged {
      FieldWarning(message: "Already added.")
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
    .textContentType(.name)
    .textInputAutocapitalization(.never)
    .autocorrectionDisabled()
    .focused($focused)
  }
}
