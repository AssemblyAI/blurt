import BlurtDesign
import BlurtEngine
import BlurtiOSCore
import SwiftUI

struct DictationDetail: View {
  let id: UUID
  let library: DictationLibrary
  @Environment(\.dismiss)
  private var dismiss
  @State private var confirming = false

  var body: some View {
    if let entry = library.entries.first(where: { $0.id == id }) {
      detail(entry)
    } else {
      // The other tab can delete this note while the list behind it is
      // offscreen. Dismiss the missing detail when it becomes visible.
      ContentUnavailableView("Dictation Deleted", systemImage: "trash")
        .onAppear { dismiss() }
    }
  }

  private func detail(_ entry: SavedTranscript) -> some View {
    ScrollView {
      VStack(alignment: .leading, spacing: DesignTokens.Metrics.appStackGap) {
        Text(entry.date, format: .dateTime.year().month(.wide).day().hour().minute())
          .font(.subheadline)
          .foregroundStyle(BlurtBrand.muted)
        if let style = entry.style { Text(style).font(.subheadline.weight(.medium)) }
        Text(entry.text).textSelection(.enabled)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding()
      .frame(maxWidth: DesignTokens.Metrics.appReadableWidth)
    }
    .navigationTitle("Dictation")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        CopyDictationButton(entry: entry)
      }
      .transcriptPriority(isCopy: true)
      ToolbarSpacer(.fixed, placement: .topBarTrailing)
      ToolbarItemGroup(placement: .topBarTrailing) {
        ShareLink(item: entry.text)
        Button("Delete", systemImage: "trash", role: .destructive) { confirming = true }
          .confirmationDialog("Delete this dictation?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { library.delete(id) }
          }
      }
      .transcriptPriority(isCopy: false)
    }
  }
}
