#if os(macOS)
  public import Foundation
  import UniformTypeIdentifiers

  private enum AudioFileFilter {
    /// Whether a URL is worth trying: a file whose type is audio or video.
    static func accepts(_ url: URL) -> Bool {
      guard url.isFileURL, let type = UTType(filenameExtension: url.pathExtension) else {
        return false
      }
      return type.conforms(to: .audiovisualContent)
    }
  }

  // The model's file-type rules, and the refusal of a file that
  // breaks them, split from TranscriptsModel.swift for the file-length budget.
  @MainActor
  extension TranscriptsModel {
    /// Whether a URL is worth trying: a file whose type is audio or video.
    static func accepts(_ url: URL) -> Bool { AudioFileFilter.accepts(url) }

    /// Transcribes every audio or video file among `urls` — dropped on the
    /// window or the Dock icon, or opened from Finder's Open With — opening the
    /// first on the page and running the rest in the Library, or says why none
    /// was accepted. Never over a recording: it owns the sheet until it's saved.
    public func openFiles(_ urls: [URL]) {
      guard !isRecordingBusy else {
        return
      }
      let accepted = urls.filter(Self.accepts)
      guard let first = accepted.first else {
        refuse(urls.first)
        return
      }
      for url in accepted.dropFirst() {
        transcribe(url, show: false)  // mutate-ok: transcribe(first) immediately opens the first page
      }
      transcribe(first)
    }

    /// Shows why files that held no audio or video weren't transcribed.
    private func refuse(_ url: URL?) {
      reset()
      transition(
        to: .failed(
          fileName: url?.lastPathComponent ?? "Dropped item",
          message: "Choose an audio or video file."
        )
      )
    }
  }
#endif
