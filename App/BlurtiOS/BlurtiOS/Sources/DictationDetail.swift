import BlurtDesign
import BlurtEngine
import SwiftUI

struct DictationDetail: View {
  let entry: SavedTranscript
  let delete: () -> Void
  @Environment(\.dismiss)
  private var dismiss
  @State private var confirming = false

  var body: some View {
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
      ToolbarItemGroup(placement: .topBarTrailing) {
        ShareLink(item: entry.text)
        Button("Delete", systemImage: "trash", role: .destructive) { confirming = true }
          .confirmationDialog("Delete this dictation?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Delete Dictation", role: .destructive) {
              dismiss()
              delete()
            }
          }
      }
      .transcriptPriority(isCopy: false)
    }
  }
}
