// mutate-not-target: Recording task lifetimes, file I/O and timed sheet dismissal depend on the live recorder and clock.
#if os(macOS)
  import Foundation

  // The Record button's half of `TranscriptsModel`: start, pause, stop, discard,
  // and saving what the live transcription heard.

  @MainActor
  extension TranscriptsModel {
    /// A recording is running or finishing: the sheet is its, and nothing else
    /// may take it.
    public var isRecordingBusy: Bool {
      switch state {
      case .recording, .finishingRecording:
        true

      default:
        false
      }
    }

    /// Starts recording the microphone and system audio together, streaming
    /// both to the realtime API so the transcript appears as it's spoken.
    /// `byUser` is false when a meeting started it (`MeetingAutoRecord`).
    ///
    /// Takes the page over from whatever it shows (`canRecord`): a file going
    /// up carries on in the Library, as it does when Back leaves it; transforms
    /// on their way finish into the entry they were asked for rather than being
    /// thrown away; and a clip playing stops, or the recording — which takes
    /// the Mac's audio too — would capture it.
    public func startRecording(byUser: Bool = true) {
      guard canRecord else {
        return
      }
      guard let apiKey = apiKey(), !apiKey.isEmpty else {
        transition(to: .failed(fileName: "Recording", message: BlurtError.apiKeyMissing.localizedDescription))
        return
      }
      player.stop()
      // Let go of them uncancelled: `fetch` saves each to its own entry.
      tasks = [:]
      reset()
      let url = recordingsDirectory.appending(path: TranscriptStore.recordingFileName(at: .now))
      let realtime = makeLiveSession(apiKey)
      // One ordered feed from the recorder's queue to the socket: the recorder
      // yields each slice as it is mixed, and a single task sends them in turn.
      let (audio, feed) = AsyncStream.makeStream(of: Data.self)
      let pump = Task {
        for await slice in audio { await realtime.send(slice) }
      }
      do {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try recorder.start(to: url) { feed.yield($0) }
      } catch {
        feed.finish()
        pump.cancel()
        // The session exists already, its turns being read: close it, or it
        // waits on a socket that never opens.
        Task { await realtime.cancel() }
        transition(to: .failed(fileName: "Recording", message: error.localizedDescription))
        return
      }
      transition(to: .recording)
      Task { await realtime.start() }
      recording = Recording(
        url: url,
        realtime: realtime,
        audio: feed,
        pump: pump,
        turns: applyTurns(from: realtime),
        quietStop: RecordingQuietStop(now: .now)
      )
      watchForQuiet(url)
      if byUser { noteUserStartedRecording() }
    }

    /// Applies `realtime`'s turns to the live transcript as they arrive. Every
    /// update is checked against the recording it belongs to, as `watchForQuiet`
    /// is: a session that outlives its recording must not write its turns into the
    /// next one's transcript, or end it when it fails.
    private func applyTurns(from realtime: any LiveTranscribing) -> Task<Void, Never> {
      Task { [weak self] in
        do {
          for try await turn in realtime.turns {
            guard let self, recording?.realtime === realtime else {
              return
            }
            live.apply(turn)
            if turn.transcript.trimmedNonEmpty() != nil { recording?.quietStop.heard(at: .now) }
          }
        } catch {
          guard let self, recording?.realtime === realtime else {
            return
          }
          liveTranscriptionFailed(error)
        }
      }
    }

    /// Ends the recording at `url` once nothing has been said for
    /// `RecordingQuietStop.after` — the conversation is over even if no one
    /// pressed Stop, or the meeting app still holds the mic. Paused time
    /// doesn't count. Stops as the user would: an auto-recorded meeting that's
    /// somehow still on isn't recorded again until it ends. The watch ends by
    /// itself once that recording does, however it ended.
    private func watchForQuiet(_ url: URL) {
      Task { [weak self] in
        while true {
          try? await Task.sleep(for: RecordingQuietStop.checkInterval)
          guard let self, isRecording, let recording, recording.url == url else {
            return
          }
          if !isPaused, recording.quietStop.isOver(now: .now) {
            stopRecording()
            return
          }
        }
      }
    }

    /// Pauses or resumes the recording. Paused, nothing is captured, written
    /// or sent — the live session just waits — and the clock stops. The socket
    /// stays open on purpose: the session has no idle timeout unless one is
    /// asked for (`inactivity_timeout`, which Blurt doesn't send), and reopening
    /// would restart turn numbering mid-transcript.
    public func togglePause() {
      guard isRecording else {
        return
      }
      if let pausedAt {
        do {
          try recorder.resume()
          clockStart += Date.now.timeIntervalSince(pausedAt)
          self.pausedAt = nil
          recording?.quietStop.heard(at: .now)
        } catch {
          liveTranscriptionFailed(error)
        }
      } else {
        recorder.pause()
        pausedAt = .now
      }
    }

    /// Stops recording, lets the last audio and the last turn's final arrive,
    /// then saves the live transcript and opens it.
    /// `byUser` is false when a meeting's end stopped it (`MeetingAutoRecord`);
    /// a long silence (`watchForQuiet`) stops it as the user would.
    public func stopRecording(byUser: Bool = true) {
      stopRecording(byUser: byUser, on: ContinuousClock())
    }

    func stopRecording(byUser: Bool, on clock: some Clock<Duration>) {
      guard isRecording, let recording else {
        return
      }
      if byUser { noteUserStoppedRecording() }
      endCapture(recording, dropUnsent: false)
      let stoppedAt = clock.now
      transition(to: .finishingRecording)
      Task { [weak self] in
        await recording.pump.value
        await recording.realtime.finish()
        await recording.turns.value
        self?.saveRecording(recording.url, on: clock, stoppedAt: stoppedAt)
      }
    }

    /// Stops and throws the recording away, file and all.
    public func discardRecording() {
      guard isRecording, let recording else {
        return
      }
      noteUserStoppedRecording()
      endCapture(recording, dropUnsent: true)
      Task { await recording.realtime.cancel() }
      OwnedAudioCleanup.remove(recording.url, reason: "discarded recording")
      self.recording = nil
      reset()
      transition(to: .idle)
    }

    private func saveRecording<C: Clock>(_ url: URL, on clock: C, stoppedAt: C.Instant) where C.Duration == Duration {
      recording = nil
      let entry = recordingEntry(at: url)
      // The recording is over: leave `.recording` / `.finishingRecording` behind
      // before `transcribe(entry)` or `add(entry)` -> `open(entry)` takes the
      // sheet, since both ignore calls while a recording holds it.
      transition(to: .idle)
      // A partial file must never replace a fuller live transcript.
      if recorder.fileWriteFailed {
        incompleteRecording = true
        if entry.needsTranscription {
          keepUntranscribed(entry)
        } else {
          add(entry)
        }
      } else if entry.needsTranscription {
        keepUntranscribed(entry)
        transcribe(entry)
      } else {
        add(entry)
        diarize(entry)
      }
      // Count from capture ending, even if the final turn took time. Leaving
      // this page cancels the return in reset(), including when reopened later.
      let deadline = stoppedAt.advanced(by: .seconds(5 * 60))
      recordingReturn = Task { [weak self, id = entry.id] in
        try? await clock.sleep(until: deadline, tolerance: nil)
        guard !Task.isCancelled, let self,
          isTranscribing(id) || (state == .finished && openEntry?.id == id)
        else {
          return
        }
        // As when a new meeting takes over, let pending notes finish into
        // their own entry even though the page is going away.
        tasks = [:]
        dismiss()
      }
    }

    /// The recording at `url` as a Library entry, holding what the live
    /// transcription heard — or no text at all (`needsTranscription`) when it
    /// heard nothing. The one shape a stop, a failed socket and a quit all save.
    private func recordingEntry(at url: URL) -> SavedTranscript {
      let text = live.text
      guard text.trimmedNonEmpty() != nil else {
        return SavedTranscript(kind: .recording, date: .now, text: "", fileURL: url)
      }
      return SavedTranscript(kind: .recording, date: .now, text: text, fileURL: url, plainText: live.plainText)
    }

    /// The socket failed mid-recording: stop, and keep what was transcribed.
    /// The error itself needn't reach the user — the audio file is complete up
    /// to here either way, and the async pass `saveRecording` starts
    /// transcribes all of it, replacing the cut-short live text. Only if that
    /// fails too does the entry keep the partial live transcript.
    /// Also the way out when the recorder can't resume, where the socket is
    /// still open: it is closed here, and its turns stop, rather than left
    /// running into the next recording.
    private func liveTranscriptionFailed(_: any Error) {
      guard isRecording, let recording else {
        return
      }
      // Keep the active meeting suppressed so the next probe does not restart
      // a recording into the same failing socket or recorder state.
      noteUserStoppedRecording()
      endCapture(recording, dropUnsent: true)
      recording.turns.cancel()
      Task { await recording.realtime.cancel() }
      saveRecording(recording.url, on: ContinuousClock(), stoppedAt: .now)
    }

    /// Upgrades a recording's live transcript to a diarized one: the saved
    /// audio goes to the async API with speaker labels, which separate voices
    /// far better than the realtime stream does on one mixed-down channel. The
    /// live text stands until it returns; then the entry — and the sheet, if it
    /// has it open — shows the labelled transcript, with Plain text beside it.
    /// Best-effort: on failure the live transcript simply stays.
    func diarize(_ entry: SavedTranscript) {
      guard let url = entry.fileURL else {
        return
      }
      Task { [weak self, transcriber] in
        let result = try? await transcriber.transcribe(fileAt: url) { _ in
          // No progress shown: the page has the live text meanwhile.
        }
        guard let result, let self,
          result.text.trimmedNonEmpty() != nil,
          let diarized = fillIn(entry.id, with: result)
        else {
          return
        }
        // `fillIn` titles the better text: the title so far came from the live one.
        if openEntry?.id == entry.id { refreshReplacedTranscript(of: diarized) }
      }
    }

    /// The app is quitting (`applicationWillTerminate`, a Sparkle relaunch
    /// included): no `deinit` runs and no task resumes after this, so whatever
    /// is in flight is finished here, synchronously. A recording's file is
    /// closed — left open, the `.m4a` never gets its index and won't play — and
    /// what the live transcription heard is saved with it; then the history is
    /// written. The diarized pass a normal stop starts can't run now; the entry
    /// keeps the live transcript and the audio. A recording that heard nothing
    /// live is still kept, untranscribed (`needsTranscription`), as a failed
    /// pass's is: the Library offers it again rather than leaving the file with
    /// nothing pointing at it.
    public func prepareForExit() {
      recorder.stop()
      if let recording {
        self.recording = nil
        history.insert(recordingEntry(at: recording.url), at: 0)
      }
      flushHistory()
    }

    /// Writes the history now, in place of the pending debounced save, queued
    /// behind any write already under way so this one lands last — merged with
    /// the saved file if that hasn't been read in yet (`TranscriptWriter.saveNow`).
    private func flushHistory() {
      pendingSave?.cancel()
      writer.saveNow(history)
    }

    /// Stops capturing and ends the audio feed — every way a recording ends.
    /// `dropUnsent` also abandons audio not yet sent, for an ending that won't
    /// wait for the live transcript to finish.
    private func endCapture(_ recording: Recording, dropUnsent: Bool) {
      recorder.stop()
      recording.audio.finish()
      if dropUnsent { recording.pump.cancel() }
    }
  }
#endif
