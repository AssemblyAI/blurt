import AppKit
import BlurtEngine
import SwiftUI

/// An entry's actions — the list's contextual menu, and VoiceOver's actions on
/// the row.
struct EntryActions: View {
  let entry: SavedTranscript
  let model: TranscriptsModel
  let rename: () -> Void
  let delete: () -> Void

  var body: some View {
    // A file or recording kept without a transcript opens by transcribing
    // (`TranscriptsModel.open`), so the action says that — unless it's on its
    // way already, or ended while its page was closed, which open to show
    // that — and it has no text to copy yet.
    Button(entry.needsTranscription && model.job(for: entry) == nil ? "Transcribe" : "Open") { model.open(entry) }
    if entry.isCutShort {
      Button("Transcribe Again") { model.retryFullPass(entry) }
        .disabled(model.fullPasses.contains(entry.id))
    }
    if entry.hasAudio {
      let play = model.isPaused(entry) ? "Resume" : "Play"
      Button(model.isPlaying(entry) ? "Stop" : play) { model.togglePlayback(entry) }
    }
    if !entry.needsTranscription {
      Button("Copy") { NSPasteboard.copyAnnounced(entry.text) }
    }
    if entry.kind == .recording {
      Button("Rename", action: rename)
    }
    // Gated on `hasAudio` and resolved on click: `audioURL` resolves a file's
    // bookmark, file-system work this menu is built too often to repeat.
    if entry.hasAudio {
      Button("Show in Finder") {
        if let url = entry.audioURL, FileManager.default.fileExists(atPath: url.path) {
          NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
          NSSound.beep()
        }
      }
    }
    Divider()
    Button("Delete…", role: .destructive, action: delete)
  }
}
