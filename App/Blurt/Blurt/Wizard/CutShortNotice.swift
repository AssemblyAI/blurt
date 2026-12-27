import BlurtEngine
import SwiftUI

/// Heads a recording whose text is missing part of its audio: the live
/// transcription was lost, and the whole file hasn't been transcribed yet.
struct CutShortNotice: View {
  let entry: SavedTranscript
  let model: TranscriptsModel

  var body: some View {
    if model.fullPasses.contains(entry.id) {
      ProgressLine("Transcribing the full recording…")
    } else {
      VStack(alignment: .leading, spacing: 8) {
        Label("This transcript is missing part of the recording.", systemImage: "exclamationmark.triangle")
          .fixedSize(horizontal: false, vertical: true)
        Button("Try Again") { model.retryFullPass(entry) }
      }
    }
  }
}
