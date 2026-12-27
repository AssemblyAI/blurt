#if os(macOS)
  import Foundation

  extension SavedTranscript {
    /// The recording at `url` as a Library entry, holding what the live
    /// transcription heard — or no text at all (`needsTranscription`) when it
    /// heard nothing. The one shape a stop, a lost socket and a quit all save.
    /// `cutShort` marks text the file's own transcription still has to complete,
    /// which it never does when `fileIsPartial`: that mustn't replace fuller text.
    init(recordingAt url: URL, live: LiveTranscript, cutShort: Bool, fileIsPartial: Bool) {
      guard live.text.trimmedNonEmpty() != nil else {
        self.init(kind: .recording, date: .now, text: "", fileURL: url)
        return
      }
      self.init(kind: .recording, date: .now, text: live.text, fileURL: url, plainText: live.plainText)
      if cutShort, !fileIsPartial { gap = .cutShort }
    }

    /// A read-aloud clip as a Library entry.
    init(_ clip: ReadClip) {
      self.init(kind: .readAloud, date: .now, text: clip.text, fileURL: clip.audioURL, request: clip.request)
    }
  }
#endif
