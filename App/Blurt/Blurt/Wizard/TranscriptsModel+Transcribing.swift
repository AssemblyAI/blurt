import AssemblyAI
import BlurtAssemblyAI
import BlurtEngine
import Foundation

extension TranscriptsModel {
  /// Transcribes a file dropped on the window or picked with Browse: saved to
  /// the Library at once, with no transcript yet (`needsTranscription`), and
  /// opened on its progress. Saved first so the run has a home there: back
  /// to the Library leaves it going, its row showing how far it has got.
  ///
  /// Never over a recording: a file dropped while one runs is refused, or the
  /// recording would be left capturing with no page to stop it.
  func transcribe(_ url: URL) {
    guard !isRecordingBusy else {
      return
    }
    let entry = SavedTranscript(kind: .file, date: .now, text: "", fileURL: url)
    history.insert(entry, at: 0)
    save()
    transcribe(entry)
  }

  /// Opens `entry` — a file or recording saved without a transcript — on its
  /// transcription's progress, starting the run unless one is already going.
  ///
  /// The run belongs to the entry, not the page: going back (or Esc) leaves it
  /// running in the Library. It ends with a transcript, a failure, or the
  /// entry's deletion (`cancelTranscription`) — or the app quitting, which
  /// leaves the entry untranscribed, for the Library to offer again.
  func transcribe(_ entry: SavedTranscript) {
    guard !isRecordingBusy, let url = entry.fileURL else {
      return
    }
    reset()
    // One already on its way only has its page opened.
    if jobs[entry.id]?.isRunning != true { start(entry.id, at: url) }
    state = .transcribing(id: entry.id, fileName: entry.title)
  }

  /// Opens an entry with no transcript yet: its progress if it's on its way,
  /// why it ended if that happened while the page was closed, or a new run.
  func openUntranscribed(_ entry: SavedTranscript) {
    guard case let .failed(message, canRetry) = jobs[entry.id] else {
      retranscribe(entry)
      return
    }
    guard !isRecordingBusy else {
      return
    }
    // Said once: opened again, the entry tries again, as any untranscribed one does.
    jobs[entry.id] = nil
    reset()
    state = .failed(fileName: entry.title, message: message, retry: canRetry ? entry : nil)
  }

  /// Transcribes again a file or recording kept without a transcript — Try
  /// Again on the failure page, or opening it from the Library.
  func retranscribe(_ entry: SavedTranscript) {
    guard history.contains(where: { $0.id == entry.id }) else {
      return
    }
    transcribe(entry)
  }

  /// Stops the run for the entry `id`, if there is one — it's being deleted.
  func cancelTranscription(of id: SavedTranscript.ID) {
    jobTasks.removeValue(forKey: id)?.cancel()
    jobs[id] = nil
  }

  private func start(_ id: SavedTranscript.ID, at url: URL) {
    jobs[id] = .running(.uploading(fractionSent: 0))
    jobTasks[id] = Task { [weak self, transcriber] in
      let outcome: Result<FileTranscription, any Error>
      do {
        outcome = .success(
          try await transcriber.transcribe(fileAt: url) { phase in
            Task { @MainActor in self?.advance(id, to: phase) }
          }
        )
      } catch {
        outcome = .failure(error)
      }
      guard !Task.isCancelled, let self else {
        return
      }
      finish(id, with: outcome)
    }
  }

  /// Moves a run's progress on. Each report hops to the main actor on its own,
  /// so one can land late: an upload's never follows its transcription. A
  /// step under half a percent isn't drawn — the bar wouldn't visibly move.
  private func advance(_ id: SavedTranscript.ID, to phase: AsyncTranscriptionClient.Phase) {
    guard case .running(let current) = jobs[id] else {
      return
    }
    switch (current, phase) {
    case (.transcribing, .uploading):
      return

    case let (.uploading(sent), .uploading(sending)) where sending < 1 && abs(sending - sent) < 0.005:
      return

    default:
      jobs[id] = .running(phase)
    }
  }

  /// Saves, or reports, what a run came back with: the transcript fills its
  /// entry in, opened if its page is showing; a failure is shown there, or
  /// kept for when the entry is next opened.
  private func finish(_ id: SavedTranscript.ID, with outcome: Result<FileTranscription, any Error>) {
    jobTasks[id] = nil
    jobs[id] = nil
    let showing = isTranscribing(id)
    guard let index = history.firstIndex(where: { $0.id == id }) else {
      // Deleted meanwhile: nothing to fill in, or to say it failed for.
      if showing { state = .idle }
      return
    }
    let entry = history[index]
    switch outcome {
    case .success(let result) where result.text.trimmedNonEmpty() == nil:
      // Quiet audio, or a language the service didn't detect, is no reason to
      // delete the entry — a recording's audio is the user's. Deleting it is
      // theirs to do, from the Library. No Try Again: the same audio would be
      // uploaded, and billed, only to find no speech again.
      let what = entry.kind == .recording ? "recording" : "file"
      fail(entry, showing: showing, message: "No speech was found in that \(what).", canRetry: false)

    case .success(let result):
      history[index].replaceTranscript(result.text, plain: result.plainText)
      save()
      let transcribed = history[index]
      if showing { open(transcribed) }
      Task { [weak self] in await self?.applyTitle(to: transcribed) }

    case .failure(let error):
      // A failure isn't "no speech": the entry stays, untranscribed, rather
      // than costing the user the audio over a network blip.
      fail(entry, showing: showing, message: error.localizedDescription, canRetry: true)
    }
  }

  private func fail(_ entry: SavedTranscript, showing: Bool, message: String, canRetry: Bool) {
    guard showing else {
      jobs[entry.id] = .failed(message: message, canRetry: canRetry)
      return
    }
    state = .failed(fileName: entry.title, message: message, retry: canRetry ? entry : nil)
  }
}
