import AppKit
import BlurtEngine

extension AppCoordinator {
  /// Hooks the router's reads and jobs up to the pill, the cues and the music
  /// pause.
  func wirePill(to router: SelectionSpeechRouter) {
    // A read wears the dictation pill — speaker and meter, the meter following the
    // voice — between the same start and stop cues. Pill first, then the cue,
    // as `render(_:)` orders them.
    router.speechStarted = { [weak self] in
      self?.pendingSpeechFailure = nil
      self?.isReadingAloud = true
      self?.overlay?.show(state: .speaking)
      self?.cues.speechStarted()
    }
    router.speechEnded = { [weak self] in
      guard let self else {
        return
      }
      isReadingAloud = false
      // Back to what the session is doing — a capture or transcription still
      // under way — or any network failure that ended the read, and never a
      // dictation's old notice (the engine's rule).
      let next = pendingSpeechFailure ?? lastPhase.overlayStateAfterSpeech
      pendingSpeechFailure = nil
      overlay?.show(state: next)
      cues.speechEnded()
    }
    // A rewrite or a command shows as working while it runs, then as its
    // outcome: Pasted (Done, for a command), Copied or the error, the notices a
    // dictation ends with. Abandoned by a press, the pill goes back to what the
    // session is doing.
    router.jobPill = { [weak self] state in
      guard let self else {
        return
      }
      overlay?.show(state: state ?? lastPhase.overlayStateAfterSpeech)
    }
    router.speechLevel = { [weak self] level in self?.overlay?.pushLevel(level) }
    // An ask's music stays paused through its answer, a job's until it's done.
    router.pressSettled = { [weak self] in self?.media.pressSettled() }
    // Show a network failure on the pill as well as beeping so the user knows
    // why the read stopped.
    router.speechFailed = { [weak self] error in
      NSSound.beep()
      guard let self, let failure = NetworkFailure.classify(error) else {
        return
      }
      let notice = OverlayUIState.error(message: error.localizedDescription, notice: failure.pillNotice)
      if isReadingAloud {
        pendingSpeechFailure = notice
      } else {
        overlay?.show(state: notice)
      }
    }
  }

  /// Spawns a MainActor observer that runs `action` for each value of `stream`
  /// until cancelled — the shared shape behind the level/transcript observers.
  func observe<Value>(
    _ stream: AsyncStream<Value>,
    _ action: @escaping @MainActor (AppCoordinator, Value) -> Void
  ) -> Task<Void, Never> {
    observe(stream: { stream }, perform: action)
  }

  /// Spawns a MainActor observer over an asynchronously obtained `AsyncStream`,
  /// shared by the session phase/preview streams as well as direct streams.
  func observe<Value>(
    stream makeStream: @escaping @MainActor () async -> AsyncStream<Value>,
    perform action: @escaping @MainActor (AppCoordinator, Value) -> Void
  ) -> Task<Void, Never> {
    Task { [weak self] in
      let stream = await makeStream()
      for await value in stream {
        guard let self else {
          return
        }
        if Task.isCancelled {
          return
        }
        action(self, value)
      }
    }
  }

  /// Forwards revisable live dictation previews from `DictationSession` to the
  /// overlay pill's floating preview bubble.
  func observePreviews() -> Task<Void, Never> {
    let pipeline = session
    return observe(
      stream: { await pipeline.previewStream(alreadyShowing: "") },
      perform: { $0.overlay?.pushPreview($1) }
    )
  }
}
