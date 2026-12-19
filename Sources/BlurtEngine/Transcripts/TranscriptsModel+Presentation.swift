#if os(macOS)
  // What the transcript page and the Library's rows say about the model's
  // state: the page's heading, what VoiceOver announces as the state moves,
  // and each row's hint. Read off the state alone, so they're tested here
  // rather than in the views that show them.
  @MainActor
  extension TranscriptsModel {
    /// Whether the page has a title: a saved recording's or file's, or a file
    /// going up — never an entry whose title is only the start of its text,
    /// nor a recording under way, whose live header ("● Recording 17:26")
    /// already says so.
    public var showsPageTitle: Bool {
      switch state {
      case .finished:
        openEntry?.isTranscript == true

      case .recording, .finishingRecording, .idle:
        false

      case .transcribing, .failed:
        true
      }
    }

    /// What the page is headed with: the saved entry's title (the LLM's once
    /// it lands), the file going up, or the recording.
    public var pageTitle: String {
      switch state {
      case .finished:
        openEntry?.title ?? ""

      case .transcribing(let id):
        history.first { $0.id == id }?.title ?? ""

      case .failed(let fileName, _, _):
        fileName

      case .recording, .finishingRecording:
        "Recording"

      case .idle:
        ""
      }
    }

    /// The VoiceOver hint for `entry`'s Library row: what opening it does —
    /// the transcript, or for one without, its run's progress, why the run
    /// ended, or a new run.
    public func rowHint(for entry: SavedTranscript) -> String {
      guard entry.needsTranscription else {
        return "Opens the transcript"
      }
      return switch jobs[entry.id] {
      case .running:
        "Shows transcription progress"

      case .failed:
        "Shows why transcription stopped"

      case nil:
        "Starts transcription"
      }
    }
  }

  extension TranscriptsModel.State {
    /// What VoiceOver announces as the page moves to this state — the page's
    /// replacement is silent otherwise. Nil for a state that says nothing new.
    public var announcement: String? {
      switch self {
      case .finished:
        "Transcript ready"

      case .failed(_, let message, _):
        message

      case .recording:
        "Recording"

      case .idle, .transcribing, .finishingRecording:
        nil
      }
    }
  }
#endif
