#if os(macOS)
  public import Foundation
  public import Observation
  import os

  /// The main window's transcriptions: files dropped or browsed for, recordings
  /// made with Record, the saved history of all of them, and the stock
  /// transforms of whichever one the sheet has open.
  ///
  /// A recording is transcribed by the async API (`FileTranscriber`), so it can
  /// be any length; a transform runs over the stored transcript on the LLM
  /// Gateway (`TranscriptLLM`). Every transcript, and every transform fetched for
  /// it, is saved (`TranscriptStore`) — so reopening one, or going back to
  /// **Full**, the transcript itself, costs nothing.
  ///
  /// Provider-neutral: the host hands in the transcriber, the live session, the
  /// LLM and the player (`BlurtAssemblyAI` and the Mac app supply them), so the
  /// whole flow runs under `swift test` with doubles.
  @preconcurrency
  @MainActor
  @Observable
  public final class TranscriptsModel {
    public enum State: Equatable, Sendable {
      case idle
      /// The page is showing the run for the entry `id` (its progress: `jobs`).
      case transcribing(id: SavedTranscript.ID)
      /// Recording, with the live transcript streaming into `live`.
      case recording
      /// Stopped; the last audio and the last turn's final are on their way.
      case finishingRecording
      /// A saved entry is open (`openEntry`).
      case finished
      /// `retry`: a recording kept untranscribed, for Try Again.
      case failed(fileName: String, message: String, retry: SavedTranscript? = nil)
    }

    /// What one facet's text area shows.
    public enum Content: Equatable, Sendable {
      case loading
      case ready(String)
      case failed(String)
    }

    /// One recording in flight, and when it last heard a word (`+Recording.swift`).
    struct Recording {
      let url: URL
      let realtime: any LiveTranscribing
      let audio: AsyncStream<Data>.Continuation
      let pump: Task<Void, Never>
      let turns: Task<Void, Never>
      var quietStop: RecordingQuietStop
    }

    enum OwnedAudioCleanup {
      static func remove(_ url: URL, reason: String) {
        do {
          try FileManager.default.removeItem(at: url)
        } catch {
          HostIdentity.current.logger("Transcripts").error("Could not remove \(reason, privacy: .public).")
        }
      }
    }

    /// The page currently presented in the main window.
    public private(set) var state = State.idle
    /// Remains true until a subsequent Library save succeeds.
    public var saveFailed: Bool { writer.saveFailed }
    /// The last recording lost audio on disk. Dismissing the warning clears this.
    public var incompleteRecording = false
    /// The facet on show. Always `.full` when a transcript opens.
    public internal(set) var selection = TranscriptFacet.full
    /// Every facet in hand for the open transcript; `.full` is the transcript.
    public internal(set) var contents: [TranscriptFacet: Content] = [:]
    /// The open transcript's speaker turns, parsed once (`showTranscript`);
    /// empty for anything without speakers told apart.
    public private(set) var fullTurns: [SpeakerTurn] = []
    /// The last custom request applied, for the Custom popover to start from.
    public internal(set) var customRequest = ""
    /// Every saved transcript, newest first.
    public internal(set) var history: [SavedTranscript] {
      didSet { refreshOpenEntry() }
    }
    /// The recording's transcript as it streams in — settled turns and the
    /// partial being spoken.
    public internal(set) var live = LiveTranscript()

    let transcriber: any FileTranscribing
    let llm: TranscriptLLM
    /// The key the model's own checks read — the same one the transcriber and
    /// the LLM are given, so a test's in-memory key is the only one consulted.
    let apiKey: @Sendable () -> String?
    /// What Record captures from (`SystemAudioRecorder`, the microphone and
    /// system audio), the live transcription it streams to (the realtime API, given
    /// the key) and where its files go. Seams for the UI tests'
    /// offline doubles (`TranscriptsModel.uiTest(store:)`), as the transcriber is.
    let recorder: any RecordingCapture
    let makeLiveSession: @Sendable (String) -> any LiveTranscribing
    let recordingsDirectory: URL
    /// Plays saved audio from the Recent list and the sheet.
    let player: any ClipPlaying
    /// Reads a task result aloud (`TranscriptsModel+Playback.swift`).
    let reading: TranscriptReading
    /// Asks whether a meeting holds the microphone (`+Meetings.swift`): Core
    /// Audio in the app, a double under test.
    let meetingObservation: @Sendable () -> MeetingAutoRecord.Observation
    /// Meetings' switch, policy, probe loop and last answer (`+Meetings.swift`).
    @ObservationIgnored var autoRecordMeetings = false
    @ObservationIgnored var meetingPolicy = MeetingAutoRecord()
    @ObservationIgnored var meetingProbe: Task<Void, Never>?
    @ObservationIgnored var lastMeetingActive = false
    @ObservationIgnored var recording: Recording?
    @ObservationIgnored var recordingReturn: Task<Void, Never>?
    /// When the recording was paused, while it is; nil while it records.
    public internal(set) var pausedAt: Date?
    /// When the recording clock reads zero: the start, moved later by every
    /// pause, so the clock counts capturing time only (`Text(timerInterval:)`).
    public internal(set) var clockStart = Date.now
    /// The ring entries already saved, so a re-pushed ring adds only what's new.
    @ObservationIgnored private var savedDictationIDs: Set<UUID> = []
    @ObservationIgnored var tasks: [TranscriptFacet: Task<Void, Never>] = [:]
    /// Every file or recording on its way to a transcript, or ended unseen, by
    /// entry id. Apart from `tasks`, which the page owns: leaving the page leaves
    /// these running. Changes only as a run starts or ends — its progress is the
    /// run's own (`Run`). Set by `TranscriptsModel+Transcribing.swift`.
    public internal(set) var jobs: [SavedTranscript.ID: Job] = [:]
    @ObservationIgnored var jobTasks: [SavedTranscript.ID: Task<Void, Never>] = [:]
    @ObservationIgnored private(set) var pendingSave: Task<Void, Never>?
    /// History writes, one at a time and in order, so an older list never lands last.
    /// It also holds writes back until the saved history is read in (`open`).
    /// Internal, like `pendingSave`: `prepareForExit`'s `flushHistory` reads them.
    let writer: TranscriptWriter

    /// The entry the sheet has open, if it's a saved one. Stored, and kept
    /// current by `history`'s `didSet`, so the sheet reads it without scanning
    /// the history — and doesn't redraw when some other entry changes.
    public private(set) var openEntry: SavedTranscript?

    /// Every service the model runs on, handed in by the host: the key the
    /// model's own checks read (the same one the transcriber and the LLM are
    /// given), the async transcriber, the transforms' LLM, the saved history,
    /// Record's capture and live session, where recordings go, the player, the
    /// read-aloud voice, and the meeting probe.
    @preconcurrency
    public init(
      apiKey: @escaping @Sendable () -> String?,
      transcriber: any FileTranscribing,
      llm: TranscriptLLM,
      store: TranscriptStore,
      recorder: any RecordingCapture,
      liveSession: @escaping @Sendable (String) -> any LiveTranscribing,
      recordingsDirectory: URL,
      player: any ClipPlaying,
      reader: TextReader,
      meetingObservation: @escaping @Sendable () -> MeetingAutoRecord.Observation = MeetingMicProbe.observation
    ) {
      self.apiKey = apiKey
      self.transcriber = transcriber
      self.llm = llm
      self.recorder = recorder
      self.makeLiveSession = liveSession
      self.recordingsDirectory = recordingsDirectory
      self.player = player
      self.reading = TranscriptReading(reader: reader)
      self.meetingObservation = meetingObservation
      // The store is read once, below, and written, only through `writer`.
      self.writer = TranscriptWriter(store: store)
      self.history = []
      // Read off the main actor: the history only grows, and launch shouldn't
      // wait on decoding it. Anything saved meanwhile stays on top.
      Task { [weak self, writer] in
        let saved = await Task.detached(priority: .userInitiated) { writer.load() }.value
        guard let self else {
          return
        }
        history = writer.open(history, saved: saved)
        await titleUntitled()
      }
    }

    /// The clock and live text must belong to the recording being shown.
    func transition(to next: State) {
      if next == .recording {
        live = LiveTranscript()
        pausedAt = nil
        clockStart = .now
      }
      state = next
    }

    /// Files and recordings saved before they had titles, or whose title
    /// request failed: asked for once more, one at a time, and only with a key
    /// — never a burst of requests that can't succeed.
    private func titleUntitled() async {
      guard apiKey()?.isEmpty == false else {
        return
      }
      for entry in history where entry.generatedTitle == nil && entry.isTranscript && !entry.needsTranscription {
        await applyTitle(to: entry)
      }
    }

    /// Asks the LLM for `entry`'s title and saves it on the entry. Best-effort:
    /// until it comes — or if it fails — the entry keeps its file name. A title
    /// for text the entry no longer holds (a recording's live transcript, since
    /// replaced by the diarized one) never replaces one for its current text,
    /// whichever request lands last; it is kept only while there is no other.
    func applyTitle(to entry: SavedTranscript) async {
      guard entry.customTitle == nil, let title = try? await llm.title(for: entry.text),
        let index = history.firstIndex(where: { $0.id == entry.id }),
        history[index].customTitle == nil,
        history[index].text == entry.text || history[index].generatedTitle == nil
      else {
        return
      }
      history[index].generatedTitle = title
      save()
    }

    /// Change only the Library name, never the file used by playback and
    /// transcription. An empty edit or an unchanged draft leaves automatic
    /// naming in place, even if the title changed while the field was open.
    public func renameRecording(_ entry: SavedTranscript, to draft: String) {
      guard let name = draft.split(whereSeparator: \.isNewline).joined(separator: " ").trimmedNonEmpty(),
        name != entry.title,
        let index = history.firstIndex(where: { $0.id == entry.id }),
        history[index].kind == .recording
      else {
        return
      }
      history[index].customTitle = name
      save()
    }

    /// Opens a saved transcript in the sheet, with every transform already
    /// fetched for it — or, for one without a transcript yet, its progress.
    public func open(_ entry: SavedTranscript) {
      guard !isRecordingBusy else {
        return
      }
      if entry.needsTranscription {
        openUntranscribed(entry)
        return
      }
      reset()
      showSavedEntry(entry)
    }

    /// A transcription finishing on its own page keeps the page's return deadline.
    func showSavedEntry(_ entry: SavedTranscript) {
      openEntry = entry
      customRequest = entry.customRequest ?? ""
      showTranscript(of: entry)
      for facet in TranscriptFacet.allCases where facet != .full && facet != .plain {
        if let text = entry.results[facet.rawValue] { contents[facet] = .ready(text) }
      }
      transition(to: .finished)
    }

    /// Puts an entry's transcript in the sheet: Full, Plain text where it
    /// differs, and — for a transcript with speakers told apart — its turns,
    /// parsed once here rather than on every render.
    func showTranscript(of entry: SavedTranscript) {
      contents[.full] = .ready(entry.text)
      contents[.plain] = entry.plainText.map(Content.ready)
      fullTurns = entry.isTranscript ? SpeakerTurn.parse(entry.text) : []
    }

    /// Refreshes the open sheet after diarization replaces a live transcript:
    /// cancels in-flight transforms so they cannot write stale results back,
    /// clears cached ones, and reloads the active view.
    func refreshReplacedTranscript(of entry: SavedTranscript) {
      reading.stop()
      tasks.values.forEach { $0.cancel() }
      tasks = [:]
      for facet in TranscriptFacet.allCases where facet != .full && facet != .plain { contents[facet] = nil }
      showTranscript(of: entry)
      if selection == .plain, entry.plainText == nil {
        selection = .full
      } else if selection != .full, selection != .plain {
        select(selection)
      }
    }

    /// Saves a new transcript at the top of the history, opens it, and asks for
    /// its title.
    public func add(_ entry: SavedTranscript) {
      history.insert(entry, at: 0)
      save()
      open(entry)
      Task { [weak self] in await self?.applyTitle(to: entry) }
    }

    /// Saves a read-aloud clip as it lands.
    public func saveReadClip(_ clip: ReadClip) {
      history.insert(
        SavedTranscript(kind: .readAloud, date: .now, text: clip.text, fileURL: clip.audioURL, request: clip.request),
        at: 0
      )
      save()
    }

    /// Re-reads the open entry after the history changed, assigning only when
    /// it did change so observers of `openEntry` aren't woken for nothing. A
    /// deleted entry keeps its last copy, for the sheet to close over (`dismiss()`).
    private func refreshOpenEntry() {
      guard let id = openEntry?.id, let current = history.first(where: { $0.id == id }) else {
        return
      }
      if current != openEntry { openEntry = current }
    }

    /// Saves every dictation in `ring` not saved yet. The ring is the session's
    /// whole history pushed after each dictation, so its entries' ids say which
    /// are new; a dictation into a secure field never reaches it.
    public func saveDictations(from ring: RecentDictations) {
      let entries = ring.newTranscripts(seen: &savedDictationIDs)
      guard !entries.isEmpty else {
        return
      }
      history.insert(contentsOf: entries, at: 0)
      save()
    }

    /// Removes a saved transcript. Audio Blurt made — a recording, a read-aloud
    /// clip — is deleted with it; a file the user brought is theirs and stays.
    /// A file or recording still on its way stops going.
    public func delete(_ entry: SavedTranscript) {
      let wasOpen = openEntry?.id == entry.id || isTranscribing(entry.id)
      cancelTranscription(of: entry.id)
      history.removeAll { $0.id == entry.id }
      save()
      if isPlaying(entry) || isPaused(entry) { player.stop() }
      if let url = entry.fileURL, entry.ownsAudio {
        OwnedAudioCleanup.remove(url, reason: "deleted transcript audio")
      }
      if wasOpen { dismiss() }
    }

    // MARK: - Sheet lifecycle

    /// Closes out the open transcript's reading and transforms; unless
    /// `keepingTranscript`, empties the sheet for whatever opens next.
    public func reset(keepingTranscript: Bool = false) {
      recordingReturn?.cancel()
      recordingReturn = nil
      reading.stop()
      tasks.values.forEach { $0.cancel() }
      tasks = [:]
      guard !keepingTranscript else {
        return
      }
      fullTurns = []
      contents = [:]
      selection = .full
      customRequest = ""
      openEntry = nil
    }

    /// Saves the history — coalesced, and written off the main actor: a burst
    /// of changes (a dictation, its title, a transform) costs one write, and the
    /// write never holds up the UI. The history is read when the delay ends, so
    /// the write is the latest list — the merged one, if the saved history was
    /// read in meanwhile. Before that read, `writer` writes nothing.
    public func save() {
      pendingSave?.cancel()
      pendingSave = Task { [weak self] in
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled, let self else {
          return
        }
        writer.save(history)
      }
    }
  }
#endif
