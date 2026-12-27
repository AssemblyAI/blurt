#if os(macOS)
  public import Foundation

  @MainActor
  extension TranscriptsModel {
    /// What the page says about a failed request.
    static func recovery(from error: any Error) -> String {
      (error as? URLError)?.code == .notConnectedToInternet
        ? "Check your internet connection and try again." : error.localizedDescription
    }

    /// Transcribes a file dropped on the window or picked with Browse: saved to
    /// the Library at once, with no transcript yet, and opened on its progress.
    /// Saved first so the run has a home there: back to the Library leaves it
    /// going, its row showing how far it has got.
    ///
    /// Never over a recording: a file dropped while one runs is refused, or the
    /// recording would be left capturing with no page to stop it.
    public func transcribe(_ url: URL) { transcribe(url, show: true) }

    /// Adds `url` to the Library and starts transcribing it, opening its page
    /// only when `show` is true so multi-file drops queue the rest cleanly.
    func transcribe(_ url: URL, show: Bool) {
      guard !isRecordingBusy else {
        return
      }
      let entry = SavedTranscript(kind: .file, date: .now, text: "", fileURL: url)
      keepUntranscribed(entry)
      if show {
        transcribe(entry)
      } else if let resolved = entry.audioURL {
        start(entry.id, at: resolved)
      }
    }

    /// Saves a file or recording `entry` with no transcript yet
    /// (`needsTranscription`), so it is in the Library — playable, in Finder,
    /// and transcribed when opened — however its transcription ends.
    func keepUntranscribed(_ entry: SavedTranscript) {
      history.insert(entry, at: 0)
      save()
    }

    /// Opens `entry` — a file or recording in the Library without a transcript
    /// — on its transcription's progress, starting the run unless one is going:
    /// a new file, Try Again, or opening one from the Library.
    ///
    /// The run belongs to the entry, not the page: going back (or Esc) leaves it
    /// running in the Library. It ends with a transcript, a failure, or the
    /// entry's deletion (`cancelTranscription`) — or the app quitting, which
    /// leaves the entry untranscribed, for the Library to offer again. Reads
    /// the audio where it is now (`audioURL`), so a file moved since still goes.
    public func transcribe(_ entry: SavedTranscript) {
      guard !isRecordingBusy, history.contains(where: { $0.id == entry.id }), let url = entry.audioURL else {
        return
      }
      reset()
      // One already on its way only has its page opened.
      let isRunning = if case .running = jobs[entry.id] { true } else { false }
      if !isRunning { start(entry.id, at: url) }
      transition(to: .transcribing(id: entry.id))
    }

    /// Opens an entry with no transcript yet: its progress if it's on its way,
    /// why it ended if that happened while the page was closed, or a new run.
    func openUntranscribed(_ entry: SavedTranscript) {
      guard case let .failed(message, canRetry) = jobs[entry.id] else {
        transcribe(entry)
        return
      }
      guard !isRecordingBusy else {
        return
      }
      // Said once: opened again, the entry tries again, as any untranscribed one does.
      jobs[entry.id] = nil
      reset()
      showFailure(of: entry, message: message, canRetry: canRetry)
    }

    /// Stops the run for the entry `id`, if there is one — it's being deleted.
    func cancelTranscription(of id: SavedTranscript.ID) {
      jobTasks.removeValue(forKey: id)?.cancel()
      jobs[id] = nil
    }

    /// Fills the entry `id` in with `result` — a file's first transcript, or a
    /// recording's diarized one — saves it, and asks for a title for the new
    /// text. Nil if the entry was deleted meanwhile.
    func fillIn(_ id: SavedTranscript.ID, with result: FileTranscription) -> SavedTranscript? {
      guard let index = history.firstIndex(where: { $0.id == id }) else {  // mutate-ok: ids are unique
        return nil
      }
      history[index].replaceTranscript(result.text, plain: result.plainText)
      save()
      let filled = history[index]
      Task { [weak self] in await self?.applyTitle(to: filled) }
      return filled
    }

    private func start(_ id: SavedTranscript.ID, at url: URL) {
      let run = Run()
      jobs[id] = .running(run)
      // One ordered channel to the main actor, keeping only the latest report:
      // a burst of upload progress collapses, and none lands out of turn.
      let (phases, reports) = AsyncStream.makeStream(
        of: FileTranscriptionPhase.self,
        bufferingPolicy: .bufferingNewest(1)
      )
      jobTasks[id] = Task { [weak self, transcriber] in
        let progress = Task {
          for await phase in phases { run.advance(to: phase) }
        }
        let outcome: Result<FileTranscription, any Error>
        do {
          outcome = .success(try await transcriber.transcribe(fileAt: url) { phase in reports.yield(phase) })
        } catch {
          outcome = .failure(error)
        }
        reports.finish()
        await progress.value
        guard !Task.isCancelled, let self else {
          return
        }
        finish(id, with: outcome)
      }
    }

    /// Saves, or reports, what a run came back with: the transcript fills its
    /// entry in, opened if its page is showing; a failure is shown there, or
    /// kept for when the entry is next opened.
    private func finish(_ id: SavedTranscript.ID, with outcome: Result<FileTranscription, any Error>) {
      jobTasks[id] = nil
      jobs[id] = nil
      let showing = isTranscribing(id)
      guard let entry = history.first(where: { $0.id == id }) else {  // mutate-ok: ids are unique
        // Deleted meanwhile: nothing to fill in, or to say it failed for.
        if showing { transition(to: .idle) }
        return
      }
      switch outcome {
      case .success(let result) where result.text.trimmedNonEmpty() == nil:
        // Quiet audio, or a language the service didn't detect, is no reason to
        // delete the entry — a recording's audio is the user's. Deleting it is
        // theirs to do, from the Library. No Try Again: the same audio would be
        // uploaded, and billed, only to find no speech again.
        let message = "Blurt couldn’t detect speech in this \(entry.kind == .recording ? "recording" : "file")."
        fail(entry, showing: showing, message: message, canRetry: false)

      case .success(let result):
        if let transcribed = fillIn(id, with: result), showing { showSavedEntry(transcribed) }

      case .failure(let error):
        // A failure isn't "no speech": the entry stays, untranscribed, rather
        // than costing the user the audio over a network blip.
        fail(entry, showing: showing, message: Self.recovery(from: error), canRetry: true)
      }
    }

    private func fail(_ entry: SavedTranscript, showing: Bool, message: String, canRetry: Bool) {
      guard showing else {
        jobs[entry.id] = .failed(message: message, canRetry: canRetry)
        return
      }
      showFailure(of: entry, message: message, canRetry: canRetry)
    }

    /// The page's failure state for `entry`, with Try Again where trying again
    /// could help.
    private func showFailure(of entry: SavedTranscript, message: String, canRetry: Bool) {
      transition(to: .failed(fileName: entry.title, message: message, retry: canRetry ? entry : nil))
    }
  }
#endif
