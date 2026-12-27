#if os(macOS)
  import Foundation

  // Transcribing a recording's whole audio file over its live text: after every
  // stop, again at launch for one still cut short, and when the user asks.
  @MainActor
  extension TranscriptsModel {
    /// Upgrades a recording's live transcript to a diarized one: the saved
    /// audio goes to the async API with speaker labels, which separate voices
    /// far better than the realtime stream does on one mixed-down channel. The
    /// live text stands until it returns; then the entry — and the sheet, if it
    /// has it open — shows the labelled transcript, with Plain text beside it.
    /// On failure the live transcript stays, and one that was cut short still
    /// says so (`SavedTranscript.gap`), for `retryFullPass` or the next launch.
    func diarize(_ entry: SavedTranscript) {
      guard let url = entry.fileURL, fullPasses.insert(entry.id).inserted else {
        return
      }
      Task { [weak self, transcriber] in
        let result = try? await transcriber.transcribe(fileAt: url) { _ in
          // No progress shown: the page has the live text meanwhile.
        }
        guard let self else {
          return
        }
        fullPasses.remove(entry.id)
        if let result { finishFullPass(of: entry.id, with: result) }
      }
    }

    /// Transcribes a cut-short recording's audio again, at the user's request.
    public func retryFullPass(_ entry: SavedTranscript) {
      if entry.isCutShort { diarize(entry) }
    }

    /// Runs the pass every cut-short recording is still owed: the app quit
    /// during it, or before it, or it failed.
    func resumeFullPasses() {
      for entry in history where entry.isCutShort { diarize(entry) }
    }

    private func finishFullPass(of id: SavedTranscript.ID, with result: FileTranscription) {
      guard result.text.trimmedNonEmpty() != nil else {
        // The whole file was read and held no more: asking again would only be
        // billed to find the same.
        if let index = history.firstIndex(where: { $0.id == id && $0.isCutShort }) {
          history[index].gap = nil
          save()
        }
        return
      }
      // `fillIn` titles the better text: the title so far came from the live one.
      if let diarized = fillIn(id, with: result), openEntry?.id == id { refreshReplacedTranscript(of: diarized) }
    }
  }
#endif
