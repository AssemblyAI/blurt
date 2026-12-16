import BlurtEngine
import SwiftUI

/// A file or recording on its way to a transcript, in the system's own linear
/// progress bar: filling as the file uploads, by its bytes sent, then
/// indeterminate while the service transcribes, which nothing measures — one
/// bar throughout, as Finder's copy shows. The label says which; a Library
/// row places it beside the bar and announces the progress separately. Reads the
/// run's phase itself, so a tick redraws this bar and nothing around it.
struct TranscriptionProgress: View {
  let run: TranscriptsModel.Run

  var body: some View {
    switch run.phase {
    case .uploading(let fractionSent):
      ProgressView(value: fractionSent) { Text(run.progressTitle) }

    case .transcribing:
      ProgressView { Text(run.progressTitle) }
        .progressViewStyle(.linear)
    }
  }
}

extension TranscriptsModel.Run {
  var progressTitle: String {
    switch phase {
    case .uploading:
      "Uploading…"

    case .transcribing:
      "Transcribing…"
    }
  }
}
