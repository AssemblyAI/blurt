import BlurtDesign
import BlurtEngine
import SwiftUI
import UIKit

struct CopyDictationButton: View {
  let entry: SavedTranscript
  var identifiesRow = false
  @State private var copied = false

  private var identifier: String {
    identifiesRow ? entry.date.formatted(date: .abbreviated, time: .shortened) : ""
  }

  var body: some View {
    Button {
      UIPasteboard.general.string = entry.text
      copied = true
      AccessibilityNotification.Announcement("Dictation copied").post()
    } label: {
      Label("Copy dictation", systemImage: copied ? "checkmark" : "doc.on.doc")
        .labelStyle(.iconOnly)
        .frame(width: DesignTokens.Metrics.glyphHit, height: DesignTokens.Metrics.glyphHit)
        .contentShape(Rectangle())
    }
    .buttonStyle(.borderless)
    .accessibilityValue(copied ? "Copied" : identifier)
    .task(id: copied) {
      guard copied else {
        return
      }
      try? await Task.sleep(for: .seconds(2))
      if !Task.isCancelled { copied = false }
    }
  }
}
