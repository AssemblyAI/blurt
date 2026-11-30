import AssemblyAI
import SwiftUI

/// A file or recording on its way to a transcript, in the system's own linear
/// progress bar: filling as the file uploads, by its bytes sent, then
/// indeterminate while the service transcribes, which nothing measures — one
/// bar throughout, as Finder's copy shows. The label says which; a Library
/// row hides it (`labelsHidden`) and says it to VoiceOver instead.
struct TranscriptionProgress: View {
  let phase: AsyncTranscriptionClient.Phase

  var body: some View {
    switch phase {
    case .uploading(let fractionSent):
      ProgressView(value: fractionSent) { Text("Uploading…") }

    case .transcribing:
      ProgressView { Text("Transcribing…") }
        .progressViewStyle(.linear)
    }
  }
}
