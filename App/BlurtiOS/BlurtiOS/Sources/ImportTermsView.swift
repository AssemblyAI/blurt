import BlurtAssemblyAI
import BlurtDesign
import BlurtEngine
import BlurtiOSCore
import SwiftUI

/// "Add these key terms?" — what a shared list opens into. Every term is
/// ticked; untick any, and Add merges the rest into Blurt's key terms
/// without duplicates.
struct ImportTermsView: View {
  let pack: TermPack
  /// The App Group the terms are added to — the coordinator's.
  let store: SharedStore
  @Environment(\.dismiss)
  private var dismiss
  @Environment(\.dynamicTypeSize)
  private var typeSize
  @State private var excluded: Set<String> = []

  var body: some View {
    let edit = KeyTermEdit(KeyTermList.join(pack.terms), existing: store.keyTerms, excluding: excluded)
    let count = edit.additions.count
    NavigationStack {
      List {
        Section {
          ForEach(pack.terms, id: \.self) { term in
            termRow(term, saved: !edit.available.contains(term))
          }
        } header: {
          selectionHeader(available: edit.available, isEmpty: count == 0)
        } footer: {
          selectionSummary(edit)
        }
      }
      .compactForm()
      .navigationTitle(pack.name)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          ConfirmToolbarButton(
            count == 0 ? "Add" : "Add \(count)",
            isDisabled: count == 0 || edit.overLimit
          ) {
            store.keyTerms = edit.applying(to: store.keyTerms)
            dismiss()
          }
        }
      }
    }
  }

  private func selectionHeader(available: Set<String>, isEmpty: Bool) -> some View {
    let stacked = typeSize.isAccessibilitySize
    let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
    return layout {
      Text(pack.from.map { "From \($0)" } ?? "Shared with you")
        .foregroundStyle(Color.primary)
        .fixedSize(horizontal: false, vertical: true)
      if available.count > 1 {
        if !stacked { Spacer() }
        Button(isEmpty ? "Select All" : "Deselect All") {
          excluded = isEmpty ? [] : available
        }
        .font(.subheadline)
        .frame(minHeight: DesignTokens.Metrics.glyphHit)
      }
    }
  }

  private func termRow(_ term: String, saved: Bool) -> some View {
    let selected = !saved && !excluded.contains(term)
    return Button {
      if selected { excluded.insert(term) } else { excluded.remove(term) }
    } label: {
      HStack {
        Text(term).foregroundStyle(Color.primary)
        Spacer()
        if saved {
          Text("Added").font(.subheadline).foregroundStyle(BlurtBrand.muted)
        } else {
          Image(systemName: selected ? "checkmark.circle.fill" : "circle")
            .foregroundStyle(selected ? BlurtBrand.accent : BlurtBrand.muted)
            .accessibilityHidden(true)
        }
      }
      .frame(minHeight: DesignTokens.Metrics.glyphHit)
      .contentShape(Rectangle())
    }
    .accessibilityAddTraits(selected ? .isSelected : [])
    .disabled(saved)
  }

  @ViewBuilder
  private func selectionSummary(_ edit: KeyTermEdit) -> some View {
    let count = edit.additions.count
    if edit.available.isEmpty {
      Text("Your list already includes all these terms.").foregroundStyle(BlurtBrand.muted)
    } else if edit.remaining == 0 {
      FieldWarning(message: "Your list is full. Delete a term in Words to make room.")
    } else if edit.overLimit {
      let remaining = edit.remaining
      FieldWarning(message: remaining == 1 ? "Select only one term." : "Select up to \(remaining) terms.")
    } else if count == 0 {
      Text("Select terms to add.")
        .foregroundStyle(BlurtBrand.muted)
    } else if let warning = edit.warning {
      FieldWarning(message: warning)
    } else {
      Text(count == 1 ? "1 term selected" : "\(count) terms selected")
        .foregroundStyle(BlurtBrand.muted)
    }
  }
}
