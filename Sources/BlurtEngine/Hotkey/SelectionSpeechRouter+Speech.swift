// mutate-not-target: the actor shell around SelectionSpeechRouting (a target); its mutants are cancellation races.

import Foundation
import os

#if os(macOS)

  // A voice sample from Settings, and a read or answer as the router's speech task: its start, meter and end on
  // the pill, guarded by generation so a stopped read's late end can't touch a
  // newer one's.
  extension SelectionSpeechRouter {
    /// Runs speech `work` and logs/reports non-cancellation failures. Returns
    /// `false` only when a cancelled task unwound with a non-`CancellationError`
    /// (e.g. a transport abort) so the caller exits without disturbing a newer read.
    private static func runSpeech(
      label: String,
      onFailure: @MainActor (any Error) -> Void,
      work: () async throws -> Void
    ) async -> Bool {
      do {
        try await work()
      } catch is CancellationError {
        // Stopped or replaced, not failed: nothing to report.
      } catch {
        guard !Task.isCancelled else {
          return false
        }
        Self.logger.error(
          "\(label, privacy: .public) failed (\(VoiceCommandRun.logName(of: error), privacy: .public)): \(error.localizedDescription, privacy: .private)"
        )
        onFailure(error)
      }
      return true
    }

    /// Speaks a short sample in the chosen voice at the chosen speed, as picking
    /// a cue sound plays it. A newer pick cuts off the one still playing.
    public func previewSample() {
      let style = ReadAloudStyleStore(defaults: defaults).style
      let name = speaker.voice(for: style.voiceID)?.name ?? "your voice"
      let sample = style.verbatim
      preview?.cancel()
      preview = Task { [weak self, speaker] in
        _ = await Self.runSpeech(
          label: "voice preview",
          onFailure: { self?.speechFailed($0) },
          work: {
            let line = "Hi, I'm \(name). This is how Blurt reads your selection."
            try await speaker.preview(line, style: sample)
          }
        )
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
        let completed = await Self.runSpeech(
          label: "read-aloud",
          onFailure: { self?.speechFailed($0) },
          work: { try await work(onLevel) }
        )
        guard completed else {
          return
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
