import AssemblyAI
import BlurtDesign
import BlurtiOSCore
import SwiftUI

/// Words owns editing. The keyboard reads the shared list when dictating or suggesting spelling.
struct KeyTermsSection: View {
  /// The App Group the terms live in — the coordinator's.
  let store: SharedStore
  let contactNames: Int
  let terms: [String]
  @Environment(\.editMode)
  private var mode
  @State private var adding = false

  var body: some View {
    Section {
      ForEach(terms, id: \.self) { term in
        Text(term)
      }
      .onDelete { offsets in
        let removed = Set(offsets.map { terms[$0] })
        store.keyTerms = store.keyTerms.filter { !removed.contains($0) }
      }
      Button("Add Key Terms", systemImage: "plus") { adding = true }
        .labelStyle(.wrapping)
        .disabled(mode?.wrappedValue.isEditing == true || terms.count >= KeyTerms.termCap)
        .sheet(isPresented: $adding) { TermEditor(store: store) }
    } header: {
      VStack(alignment: .leading) {
        LabeledContent {
          Text("\(terms.count) of \(KeyTerms.termCap)").font(.subheadline)
        } label: {
          Text("Key Terms").foregroundStyle(Color.primary).font(.headline)
        }
        if !terms.isEmpty, mode?.wrappedValue.isEditing != true {
          Text("To delete a term, swipe left or tap Edit.")
            .font(.footnote.weight(.regular))
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      .foregroundStyle(BlurtBrand.muted)
    } footer: {
      VStack(alignment: .leading) {
        if terms.isEmpty {
          Text("Add names and terms to help Blurt spell them correctly.")
        }
        if terms.count >= KeyTerms.termCap {
          Text("Delete a term to add another.")
        }
        if contactNames > 0 {
          Text("Blurt uses contact names (\(contactNames)) for dictation and leaves them out of shared lists.")
        }
      }
      .foregroundStyle(BlurtBrand.muted)
    }
  }

  /// The whole list, for a friend: a `.blurtterms` file plus the words as text.
  static func shareLink(for terms: [String]) -> some View {
    let pack = TermPack(name: "Key terms", from: nil, terms: terms)

    return ShareLink(
      item: pack,
      subject: Text("Blurt key terms"),
      message: Text(pack.plainText),
      // The share sheet's preview icon, a Transferable image rather than a view, so it
      // takes no accessibility modifiers; the sheet labels the preview with its title.
      preview: SharePreview(
        terms.count == 1 ? "1 Blurt key term" : "\(terms.count) Blurt key terms",
        // The standalone PNG is bundled outside the asset catalog.
        // swiftlint:disable:next accessibility_label_for_image prefer_asset_symbols
        image: Image("blurt-ready-logo")
      )
    ) {
      Label("Share Key Terms", systemImage: "square.and.arrow.up")
        .labelStyle(.iconOnly)
    }
  }
}
