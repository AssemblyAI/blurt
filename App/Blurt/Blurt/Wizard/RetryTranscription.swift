import AppKit
import BlurtEngine
import SwiftUI

/// A file or recording whose transcription failed: it's kept in the Library,
/// and here it can be tried again or found in Finder.
struct RetryTranscription: View {
  let entry: SavedTranscript
  let recovery: String
  let model: TranscriptsModel

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Your \(LibraryKind(entry).name.lowercased()) is saved in the Library. \(recovery)")
        .font(.callout)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
      HStack {
        Button("Try Again") { model.transcribe(entry) }
        if let url = entry.audioURL {
          Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            .disabled(!FileManager.default.fileExists(atPath: url.path))
        }
      }
    }
  }
}
