#if os(macOS)
  // What the sheet shows and who holds it, read off the model's state, and
  // closing it — split from TranscriptsModel.swift for the file-length budget.
  @MainActor
  extension TranscriptsModel {
    /// The chips the open entry offers: Plain text only where it differs from
    /// the labelled transcript — a file or recording with several speakers.
    public var availableFacets: [TranscriptFacet] {
      TranscriptFacet.allCases.filter { $0 != .plain || openEntry?.plainText != nil }
    }

    /// What the selected facet shows, when it has text — what Copy copies.
    public var selectedText: String? {
      guard case .ready(let text) = contents[selection] else {
        return nil
      }
      return text
    }

    /// Whether the recording is paused.
    public var isPaused: Bool { pausedAt != nil }

    /// Whether a recording is capturing now (not finishing).
    public var isRecording: Bool {
      if case .recording = state { true } else { false }
    }

    /// Whether Record can start: whenever no recording is running or
    /// finishing. Anything else on the page — a saved note, a file's progress,
    /// a failure — makes way for it (`startRecording`): each is a click away in
    /// the Library, and a meeting can't be recorded later.
    public var canRecord: Bool { !isRecordingBusy }

    /// Whether the page is showing the run for the entry `id`.
    public func isTranscribing(_ id: SavedTranscript.ID) -> Bool {
      if case .transcribing(id) = state { true } else { false }
    }

    /// Closes the sheet. A file or recording still on its way to a transcript
    /// runs on, in the Library (`jobs`); transforms already fetched are saved.
    ///
    /// The transcript itself stays: the sheet still draws it as it animates
    /// out, and emptied now it would shrink to a blank panel on the way.
    /// Whatever opens the sheet next resets first.
    ///
    /// Never while recording or finishing one: a stray Esc must not cost a
    /// meeting. Stop or Discard are the only ways out of a recording.
    public func dismiss() {
      guard !isRecordingBusy else {
        return
      }
      reset(keepingTranscript: true)
      transition(to: .idle)
    }
  }
#endif
