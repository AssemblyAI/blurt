import AssemblyAI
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
    let existing = store.keyTerms
    let available = Set(pack.terms.filter { !KeyTermList.contains($0, in: existing) })
    let chosen = pack.terms.filter { available.contains($0) && !excluded.contains($0) }
    let overLimit = chosen.count + existing.count > KeyTerms.termCap
    NavigationStack {
      List {
        Section {
          ForEach(pack.terms, id: \.self) { term in
            termRow(term, saved: !available.contains(term))
          }
        } header: {
          selectionHeader(available: available, isEmpty: chosen.isEmpty)
        } footer: {
          selectionSummary(chosen.count, hasNewTerms: !available.isEmpty, overLimit: overLimit)
        }
      }
      .compactForm()
      .navigationTitle(pack.name)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button(chosen.isEmpty ? "Add" : "Add \(chosen.count)") {
            store.keyTerms = KeyTermList.appending(
              KeyTermList.join(chosen),
              to: store.keyTerms,
              maxCount: KeyTerms.termCap
            )
            dismiss()
          }
          .confirmAction()
          .disabled(chosen.isEmpty || overLimit)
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
            .foregroundStyle(selected ? Color.accentColor : BlurtBrand.muted)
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
  private func selectionSummary(_ count: Int, hasNewTerms: Bool, overLimit: Bool) -> some View {
    if !hasNewTerms {
      Text("All terms are already in your list.").foregroundStyle(BlurtBrand.muted)
    } else if store.keyTerms.count >= KeyTerms.termCap {
      FieldWarning(message: "Your list is full. Delete terms in Words before adding more.")
    } else if overLimit {
      let remaining = KeyTerms.termCap - store.keyTerms.count
      FieldWarning(message: remaining == 1 ? "Select just one term." : "Select up to \(remaining) terms.")
    } else if count == 0 {
      Text("Select terms to add.")
        .foregroundStyle(BlurtBrand.muted)
    } else {
      Text(count == 1 ? "1 term selected" : "\(count) terms selected")
        .foregroundStyle(BlurtBrand.muted)
    }
  }
}
