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
      do {
        recording = try ActiveRecording.start(at: url, recorder: recorder, realtime: realtime) {
          applyTurns(from: realtime)
        }
      } catch {
        transition(to: .failed(fileName: "Recording", message: error.localizedDescription))
        return
      }
      transition(to: .recording)
      watchForQuiet(url)
      if byUser { noteUserStartedRecording() }
    }

    /// Applies `realtime`'s turns to the live transcript as they arrive. Every
    /// update is checked against the recording it belongs to, as `watchForQuiet`
    /// is: a session that outlives its recording must not write its turns into the
    /// next one's transcript, or end it when it fails.
    private func applyTurns(from realtime: any LiveTranscribing) -> Task<Void, Never> {
      Task { [weak self] in
        var failed = false
        do {
          for try await turn in realtime.turns {
            guard let self, recording?.realtime === realtime else {
              return
            }
            live.apply(turn)
            if turn.transcript.trimmedNonEmpty() != nil { recording?.quietStop.heard(at: .now) }
          }
        } catch {
          failed = true
        }
        // Turns that simply end are lost text only if the service ended them
        // with the recording still running.
        guard let self, recording?.realtime === realtime, failed || isRecording else {
          return
        }
        loseLiveText()
      }
    }

    /// The live transcription is over before the recording is. Only the text
    /// is lost: the recorder keeps writing the file, which is transcribed whole
    /// once the recording stops. While finishing, it means the last words may
    /// be missing.
    private func loseLiveText() {
      liveTextLost = true
      if isRecording { recording?.abandonLive() }
    }

    /// Ends the recording at `url` once nothing has been said for
    /// `RecordingQuietStop.after` — the conversation is over even if no one
    /// pressed Stop, or the meeting app still holds the mic. Paused time
    /// doesn't count, and nor does any once the live text is lost: silence can't
    /// be told from speech without it. Stops as the user would: an auto-recorded meeting that's
    /// somehow still on isn't recorded again until it ends. The watch ends by
    /// itself once that recording does, however it ended.
    private func watchForQuiet(_ url: URL) {
      Task { [weak self] in
        while true {
          try? await Task.sleep(for: RecordingQuietStop.checkInterval)
          guard let self, isRecording, let recording, recording.url == url else {
            return
          }
          if !isPaused, !liveTextLost, recording.quietStop.isOver(now: .now) {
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
          try recording?.resume(on: recorder)
          clockStart += Date.now.timeIntervalSince(pausedAt)
          self.pausedAt = nil
          recording?.quietStop.heard(at: .now)
        } catch {
          endFailedCapture()
        }
      } else {
        recording?.pause(on: recorder)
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
      recording.endCapture(on: recorder)
      let stoppedAt = clock.now
      transition(to: .finishingRecording)
      finishingRecording?.cancel()
      finishingRecording = Task { [weak self] in
        // A session already lost has nothing left to drain.
        var drained = false
        if self?.liveTextLost == false {
          drained = await recording.awaitFinish(on: clock, timeout: ActiveRecording.finishingTimeout)
        }
        guard !Task.isCancelled, let self, self.recording?.url == recording.url else {
          return
        }
        if !drained { liveTextLost = true }
        finishingRecording = nil
        saveRecording(recording.url, on: clock, stoppedAt: stoppedAt)
      }
    }

    /// Stops and throws the recording away, file and all — including while
    /// `.finishingRecording`, so a hung live session can always be escaped.
    public func discardRecording() {
      guard isRecordingBusy, let recording else {
        return
      }
      noteUserStoppedRecording()
      finishingRecording?.cancel()
      finishingRecording = nil
      recording.abort(on: recorder)
      OwnedAudioCleanup.remove(recording.url, reason: "discarded recording")
      self.recording = nil
      reset()
      transition(to: .idle)
    }

    private func saveRecording<C: Clock>(_ url: URL, on clock: C, stoppedAt: C.Instant) where C.Duration == Duration {
      recording = nil
      let isPartial = recorder.fileWriteFailed
      let entry = SavedTranscript(recordingAt: url, live: live, cutShort: liveTextLost, fileIsPartial: isPartial)
      // The recording is over: leave `.recording` / `.finishingRecording` behind
      // before `transcribe(entry)` or `add(entry)` -> `open(entry)` takes the
      // sheet, since both ignore calls while a recording holds it.
      transition(to: .idle)
      // A partial file must never replace a fuller live transcript.
      if isPartial { incompleteRecording = true }
      if entry.needsTranscription {
        keepUntranscribed(entry)
        if !isPartial { transcribe(entry) }
      } else {
        add(entry)
        if !isPartial { diarize(entry) }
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

    /// The recorder can't resume: stop, and keep what there is. The socket is
    /// still open, so it is closed here, and its turns stop, rather than left
    /// running into the next recording. The file is complete up to here, and
    /// its pass replaces the cut-short live text.
    private func endFailedCapture() {
      guard isRecording, let recording else {
        return
      }
      // Keep the active meeting suppressed so the next probe does not restart
      // a recording into the same recorder state.
      noteUserStoppedRecording()
      liveTextLost = true
      recording.abort(on: recorder)
      saveRecording(recording.url, on: ContinuousClock(), stoppedAt: .now)
    }

    /// The app is quitting (`applicationWillTerminate`, a Sparkle relaunch
    /// included): no `deinit` runs and no task resumes after this, so whatever
    /// is in flight is finished here, synchronously. A recording's file is
    /// closed — left open, the `.m4a` never gets its index and won't play — and
    /// what the live transcription heard is saved with it; then the history is
    /// written. The diarized pass a normal stop starts can't run now; the entry
    /// keeps the live transcript and the audio, marked cut short so the next
    /// launch runs that pass (`resumeFullPasses`). A recording that heard nothing
    /// live is still kept, untranscribed (`needsTranscription`), as a failed
    /// pass's is: the Library offers it again rather than leaving the file with
    /// nothing pointing at it.
    public func prepareForExit() {
      recorder.stop()
      if let recording {
        self.recording = nil
        let isPartial = recorder.fileWriteFailed
        let entry = SavedTranscript(recordingAt: recording.url, live: live, cutShort: true, fileIsPartial: isPartial)
        history.insert(entry, at: 0)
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
  }
#endif
