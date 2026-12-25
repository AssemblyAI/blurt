// mutate-not-target: the actor shell around SelectionSpeechRouting (a target); its mutants are cancellation races.

import Foundation
import os

#if os(macOS)

  // A voice sample from Settings, and a read or answer as the router's speech task: its start, meter and end on
  // the pill, guarded by generation so a stopped read's late end can't touch a
  // newer one's.
  extension SelectionSpeechRouter {
    /// Speaks a short sample in the chosen voice at the chosen speed, as picking
    /// a cue sound plays it. A newer pick cuts off the one still playing.
    public func previewSample() {
      let style = ReadAloudStyleStore(defaults: defaults).style
      let name = speaker.voice(for: style.voiceID)?.name ?? "your voice"
      let sample = style.verbatim
      preview?.cancel()
      preview = Task { [weak self, speaker] in
        do {
          let line = "Hi, I'm \(name). This is how Blurt reads your selection."
          try await speaker.preview(line, style: sample)
        } catch is CancellationError {
          // A newer pick cut it off: nothing to report.
        } catch {
          // A replaced preview can unwind with a transport error rather than
          // CancellationError. It must not beep over the newer sample.
          guard !Task.isCancelled else {
            return
          }
          Self.logger.error(
            "voice preview failed (\(VoiceCommandRun.logName(of: error), privacy: .public)): \(error.localizedDescription, privacy: .private)"
          )
          self?.speechFailed(error)
        }
      }
    }

    /// Cancels any Settings voice sample currently playing.
    public func stopPreview() {
      preview?.cancel()
      preview = nil
    }

    /// Reports the read the pill is showing as over, once: the meter to 0, then
    /// `speechEnded` if `speechStarted` had fired.
    func endSpeech() {
      guard activeGeneration != nil else {
        return
      }
      let didStart = activeSpeechStarted
      activeGeneration = nil
      activeSpeechStarted = false
      speechLevel(0)
      if didStart { speechEnded() }
    }

    /// Runs one read or answer as the current speech task, handing it the meter
    /// callback, and reports its start and end. `startCueDelay` holds back the
    /// start (the pill and its chime) — skipped if the speech has already
    /// ended by then.
    func run(
      startCueDelay: Duration = .zero,
      _ work: @escaping @Sendable (_ onLevel: @escaping @Sendable (Float) -> Void) async throws -> Void
    ) {
      speechGeneration += 1
      let generation = speechGeneration
      activeGeneration = generation
      activeSpeechStarted = false
      if startCueDelay == .zero {
        activeSpeechStarted = true
        speechStarted()
      } else {
        Task { [weak self, clock] in
          try? await clock.sleep(for: startCueDelay)
          guard let self, activeGeneration == generation else {
            return
          }
          activeSpeechStarted = true
          speechStarted()
        }
      }
      let onLevel: @Sendable (Float) -> Void = { [weak self] level in
        Task { @MainActor in
          guard let self, self.activeGeneration == generation else {
            return
          }
          self.speechLevel(level)
        }
      }
      speech = Task { [weak self] in
        do {
          try await work(onLevel)
        } catch is CancellationError {
          // Stopped, not failed: nothing to report.
        } catch {
          // Stopping already ended this read. Ignore its late error, including
          // URLSession's URLError.cancelled, without disturbing a newer read.
          guard !Task.isCancelled else {
            return
          }
          Self.logger.error(
            "read-aloud failed (\(VoiceCommandRun.logName(of: error), privacy: .public)): \(error.localizedDescription, privacy: .private)"
          )
          self?.speechFailed(error)
        }
        if let self, activeGeneration == generation { endSpeech() }
        // A read this router stopped was cancelled, and a newer one may already
        // be playing, so only a read that ended on its own reports back.
        guard !Task.isCancelled, let self else {
          return
        }
        speech = nil
        perform(routing.speechFinished())
      }
    }

    func startSelectionRead(id: Int) {
      selectionRead?.task.cancel()
      selectionRead = (
        id,
        Task { [weak self, readSelection] in
          let selection = await readSelection()
          guard !Task.isCancelled, let self else {
            return
          }
          if selectionRead?.id == id { selectionRead = nil }
          perform(routing.selectionResolved(selection, id: id))
        }
      )
    }

    func cancelSelectionRead(id: Int) {
      guard selectionRead?.id == id else {
        return
      }
      selectionRead?.task.cancel()
      selectionRead = nil
    }
  }
#endif
