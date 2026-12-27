import Foundation
import os

// The post-release pipeline — transcribe → inject, plus the bounded wait on the
// press-time context read — split from `DictationSession.swift` to stay within
// the lint file-length budget, like `+Commands` and `+Observation`.
//
// It also owns the *whole* upload lifecycle, including `startUpload(frames:)`,
// which `performPress` calls: the request spans press to release, and keeping it
// beside `awaitUpload` — the thing that finishes it — beats splitting one
// lifecycle across the press/release line to match the file names.
/// Failures the release pipeline itself raises, as opposed to the transport's
/// (`ChunkedUploadError`) or the transcriber's (`TranscriberError`). Declared here
/// because this is where it is raised: filed under the transport's body-stream
/// errors it read as one, and a transport test reached for it as a stand-in.
enum DictationPipelineError: Error, LocalizedError {
  /// A release reached the transcript step with no request in flight — the
  /// recording was never uploaded.
  case uploadNeverStarted

  var errorDescription: String? {
    switch self {
    case .uploadNeverStarted:
      return "The recording wasn't uploaded."
    }
  }
}

extension DictationSession {
  /// The longest `startUpload` waits for the press-time AX field-context read
  /// before opening the request without it.
  ///
  /// It bounds the *start of the upload* rather than the release path, because
  /// the streaming route puts `config` first: the context has to be settled
  /// before any audio can move. That is a better place for the wait than the one
  /// it replaced — the read is dispatched before the mic bring-up is even joined
  /// (`beginContextCapture`), so it is almost always finished before the mic is
  /// live and this hands the value straight back, and whatever it does cost is
  /// spent while the user is still speaking instead of while they wait for a
  /// transcript. Nothing is lost meanwhile: `frames` buffers, so the audio is
  /// still captured, just uploaded from slightly further behind.
  ///
  /// Against an unresponsive frontmost app the capture's serial AX round trips
  /// (each capped at ~1 s — see `FocusCapture`) could otherwise hold the upload
  /// for several seconds, and a request that opens that late has a backlog it
  /// never clears. The context is best-effort priming, so past this budget the
  /// audio moving (slightly less primed) beats the wait.
  static let contextWaitBudget: Duration = .milliseconds(500)

  /// The phase a failed paste ends in. Which injector errors are a quiet
  /// "copied" notice rather than a fault is `BlurtError.isQuietDegradation` — an
  /// exhaustive switch over the cases, so a new error that leaves the transcript
  /// on the clipboard has to be classified there instead of silently flashing
  /// red here. Everything else surfaces its real error (e.g.
  /// `.accessibilityPermissionMissing`) rather than being relabeled as a lost
  /// target. An untyped injection error left nothing on the clipboard, so it
  /// stays a genuine (reported) failure under the generic lost-target label.
  static func pasteOutcome(_ error: any Error) -> PipelinePhase {
    guard let err = error as? BlurtError else {
      return .failed(.targetAppLost)
    }
    return err.isQuietDegradation ? .noTarget : .failed(err)
  }

  /// Takes no audio: the recording was uploaded as it was captured, so the
  /// recorded blob's only remaining job — the too-short-clip check — belongs to
  /// `performRelease`, which can abandon the request without racing it.
  ///
  /// `press` is the press this dictation belongs to, taken by `performRelease`
  /// when it spawns this task, and the only press context anything below reads:
  /// the paste separator, the remember decision, the transcript log and the
  /// failure log. Never `pressContext`/`capturedContext`, which a cancel during
  /// the paste frees a later press to replace while this task is still running.
  func runTranscribeInject(press: PressContext?) async {
    // Times the full post-release hot path — dictation round trip plus the paste
    // (including the clipboard settle) — across every exit (empty transcript,
    // failure, cancel, or a completed paste).
    let pipelineInterval = Self.signposter.beginInterval(Self.pipelineSignpostName)
    defer { Self.signposter.endInterval(Self.pipelineSignpostName, pipelineInterval) }
    // No context step here any more: `startUpload` resolved the press-time AX
    // read before it opened the request, because the streaming route needs the
    // `config` part first. So `press` — which the paste separator and the log
    // below both read — was settled while the user was still speaking, and the
    // release path goes straight to the transcript. This is the second half of
    // the latency win: the old shape spent up to `contextWaitBudget` here, with
    // the user watching the pill.
    guard let transcript = await awaitUpload(press: press) else {
      return
    }
    let text = transcript.text

    // A cancel() that landed while transcribe was in flight already set
    // .cancelled and detached this task — don't inject or touch the phase.
    if Task.isCancelled {
      return
    }

    // The log keeps what the service returned; the paste and the Recent list
    // get the expanded text, and the ring also keeps the spoken version (see
    // `RecentDictations.Entry.spoken`).
    guard let prepared = PreparedDictation(text, shortcuts: textShortcutsProvider()) else {
      setPhase(.idle, for: press)
      return
    }
    // Read once for every ending below: the remember decision, what the
    // developer-mode log may keep, and how the paste leaves the words on the
    // clipboard if it can't land (see `TargetSecurity`).
    let security = press?.targetSecurity ?? .unknown
    // What the developer-mode log may keep is decided here, before the paste,
    // never from whichever press is current by the time it is written. The same
    // for a hand-back's spoken request as for a pasted dictation.
    let loggable = DictationLog.loggable(text, security: security)
    // A hand-back press ends here: the host asked for the words, not a paste.
    // Not remembered either, since the ring is what later dictations are primed
    // with and this text was never typed anywhere.
    if handsBackTranscript {
      seams.logTranscript(loggable, press?.resolved, .handedBack(prepared.spoken), transcript)
      setPhase(.handedBack(prepared.spoken), for: press)
      return
    }
    // Remember it as context for the *next* press before handing it on: the ring
    // is what supplies `stt_prompt`'s leading text, so a stretch of
    // dictation continues itself. Recorded here rather than by the host so the
    // history the request is built from is the same value the "Recent" list shows.
    //
    // Unless this went into a password field. `FocusCapture` already refuses to
    // *read* a secure field; remembering what was dictated *into* one would leak
    // the same secret the other way — replayed as a context turn on every later
    // dictation this launch, in unrelated apps. So a secure target is transcribed
    // and pasted as normal, and simply not remembered. A target whose security
    // is *unknown* — the read hasn't landed, or reached no focused element —
    // is remembered for the Recent list but never replayed (see
    // `TargetSecurity`).
    if security != .secure {
      recentDictations.record(
        prepared.text,
        at: Date(),
        spoken: prepared.spoken,
        style: pressStyle.name,
        replayable: security == .ordinary
      )
    }
    // Report every produced transcript (trimmed for display), with the ring it
    // just joined, before injection — pasted, copied, and failed-to-paste all count.
    onTranscriptDelivered?(prepared.text, recentDictations)
    // Logged once the paste has ended, so the log says whether it landed. The
    // prompt and rewrite it records are the ones the transcriber reports
    // sending (`DictationTranscript`), never rebuilt here from the press.
    let outcome = await inject(prepared.expanded, security: security, press: press)
    seams.logTranscript(loggable, press?.resolved, outcome, transcript)
  }

  /// Opens the dictation request at press and streams `frames` into it.
  ///
  /// Unstructured on purpose: the request has to outlive `performPress`'s turn
  /// and stay reachable from a later `release()` or `cancel()`, which is what
  /// `upload` is for. Nothing awaits it here — the whole point is that the
  /// upload runs while the user talks.
  ///
  /// The feed arrives as an argument rather than being fetched here, so it
  /// belongs to the capture `mic.start()` just brought up; see
  /// `MicCaptureProtocol.start()` for the race that shape rules out.
  ///
  /// The context is settled *here*, before the request opens, and that is the
  /// streaming route's doing: `config` leads the body, so there is no later
  /// moment to decide it in. The wait happens inside the upload task rather than
  /// on the actor — `beginContextCapture` dispatches the AX read off-actor
  /// precisely so a beachballing frontmost app cannot wedge `release()` or
  /// `cancel()`, and awaiting it on the actor here would hand that back.
  ///
  /// Nothing is published back afterwards: the release path reads the same
  /// `PressContext` this waits on (`performRelease` hands it to
  /// `runTranscribeInject(press:)`), so the paste separator and the
  /// developer-mode log see the read whether or not the request gets anywhere —
  /// which is what `resolveCapturedContext` used to guarantee from the release
  /// side, and what a stored copy then needed a repair pass to keep true.
  func startUpload(frames: AsyncStream<Data>) {
    // Lifted out of the actor so the task body captures Sendable values rather
    // than isolated state, the same move `performPress` makes for `transcriber`.
    // `RecordingLimits.sampleRate` needs no such hoist — it is a static on an
    // enum, and neither does `contextWaitBudget`.
    let transcriber = transcriber
    let press = pressContext
    // The press's one reading of the rewrite settings (`beginContextCapture`
    // resolved it on this press's turn): the request applies it and reports it
    // back for the log, so neither reads the settings again.
    let rewrite = pressStyle.rewrite
    let clock = clock
    let wantsPreview = previewBroadcaster.hasSubscribers
    uploadGeneration &+= 1
    let generation = uploadGeneration
    let request = Task<DictationTranscript, any Error> { [weak self] in
      let resolved = await press?.wait(within: Self.contextWaitBudget, clock: clock)
      // The request gets the read if it arrived and the press-known half if it
      // didn't, rather than nothing: key terms and the recent turns never needed
      // the AX round trip that just timed out. Only the *request* falls back —
      // `pressKnown` asserts a `targetSecurity: .ordinary` it has no business
      // asserting, and the release path, which reads that verdict, reads the
      // press's resolved value and never this one.
      let context = resolved ?? press?.pressKnown
      let onPreview: (@Sendable (String) async -> Void)?
      if !wantsPreview || resolved?.targetSecurity == .secure {
        onPreview = nil
      } else {
        onPreview = { [weak self] text in
          await self?.updateLivePreview(text, generation: generation, press: press)
        }
      }
      return try await transcriber.transcribe(
        frames: frames,
        sampleRate: RecordingLimits.sampleRate,
        context: context,
        rewrite: rewrite,
        preview: onPreview
      )
    }
    upload = request
    // Read at release otherwise — a request that dies a second into a
    // two-minute dictation would leave the user talking into it (`+EarlyFailure`).
    watchForEarlyFailure(of: request)
  }

  /// Abandons the in-flight dictation request — the streamed body can't be
  /// completed meaningfully once the audio behind it is going away, so the
  /// whole request goes rather than being left to finish on its own.
  /// Reached from `setPhase` for every terminal phase, so a dictation that ends
  /// without a transcript cannot leave a request streaming. The one explicit
  /// caller left is `stopAndCancel`, which has to run before `cancelCapture()`
  /// ends the feed.
  func cancelUpload() {
    upload?.cancel()
    upload = nil
  }

  /// Waits for the request opened at press. Returns the transcript, or nil if
  /// it failed (phase set to `.failed`, logged against `press`).
  private func awaitUpload(press: PressContext?) async -> DictationTranscript? {
    guard let inFlight = upload else {
      // Reached when a cancel cleared the handle while this task was suspended
      // in the context wait — `setPhase` abandons the upload on any terminal
      // phase, and that wait can hold for `contextWaitBudget` against an
      // unresponsive app. The cancel already claimed the phase, so leave it
      // alone: repainting it `.failed` flashes the pill red and writes a
      // developer-mode error entry for a dictation the user dismissed, the same
      // rule every other exit in this file follows.
      //
      // Without a cancel this is unreachable — `performRelease` only runs from
      // `.recording`, claimed after `startUpload()` — but a failure that
      // describes "the user spoke and nothing was uploaded" is invisible
      // otherwise, so it is surfaced rather than silently idled.
      if !Task.isCancelled {
        setPhase(.failed(.sttFailed(underlying: DictationPipelineError.uploadNeverStarted)), for: press)
      }
      return nil
    }
    // Keep the handle live across the await. `cancel()` reaches the request
    // only through it, and awaiting a `Task`'s value is *not* cancellation-aware
    // — cancelling the pipeline abandons the wait while the request runs on to
    // completion and transcribes a dictation the user already dismissed.
    //
    // Cleared only while it is still *ours*: a later press installs its own
    // upload, and clearing that one would strand a live request nothing can
    // cancel — the same trap `startUpload` avoids by taking `contextStream`
    // out of the actor's state in the turn it reads it, reached here because
    // this runs in a detached task that can outlive the press that started it.
    defer { if upload == inFlight { upload = nil } }
    do {
      return try await inFlight.value
    } catch {
      // A cancel() that landed mid-request already tore this task down and set
      // .cancelled; the transport then surfaces a cancellation-shaped error
      // (URLError(.cancelled) / CancellationError), or whatever else it was
      // failing with. Leave the claimed phase alone rather than repainting the
      // user's cancel as a red failure.
      //
      // `Task.isCancelled` alone, never the error's shape (`isCancellationShaped`),
      // the rule `Error.isAbandonment` states for a catch that has only the
      // error to go on. The one route that tears this request down mid-flight
      // is `cancel()`, which cancels `pipelineTask` before its `setPhase(.cancelled)`
      // abandons the upload, in the same actor turn. So a cancellation-shaped
      // error on a task nobody cancelled is a request the system dropped. Taking
      // that for a cancel left the phase on `.transcribing`, which no press can
      // start from: the dictation key was dead until relaunch, the pipeline's
      // form of the router's wedge (#342). It fails as `.sttFailed` instead,
      // like any other dropped request.
      if Task.isCancelled {
        return nil
      }
      // The producer refused to close a body below `RecordingLimits.minPCMBytes`.
      // `performRelease` normally catches that first and idles quietly; when the
      // producer gets there first instead, the outcome has to be the same
      // nothing rather than a red pill reading "too short to transcribe" — the
      // floor is one policy with two enforcement points, not two behaviours.
      if case TranscriberError.audioTooShort = error {
        setPhase(.idle, for: press)
        return nil
      }
      // A refused key fails as the setup blocker `.apiKeyRejected`, routed to
      // the key rather than flashing red (`transcriptionFailure`).
      setPhase(.failed(.transcriptionFailure(error)), for: press)
      return nil
    }
  }

  /// Pastes `text` over the selection in the app the last hand-back press
  /// captured: the Rewrite Selection key's rewrite, and the Compose From
  /// Instructions key's writing (over whatever is selected, else at the
  /// cursor). Through this session's
  /// injector, so it queues behind any dictation paste still settling rather
  /// than racing it on the pasteboard. No prior text and no window title, so
  /// no separating space is added: the paste replaces the selection rather
  /// than following it. Throws what `InjectorProtocol.insert` throws, the
  /// rewrite left on the clipboard for the quiet ones. (A nil title is what
  /// turns off the injector's same-window fallback: `KeyInjector.resolveInsert`.)
  ///
  /// Answers the phase a dictation's paste would have ended in — `.pasted`,
  /// `.noTarget` or `.failed` (`pasteOutcome`) — without setting it: the
  /// session is at rest, and this is not a dictation. Throws only on cancellation.
  public func replaceSelection(with text: String) async throws -> PipelinePhase {
    try await pasteResult { try await injector.insert(text, after: nil, windowTitle: nil, security: .ordinary) }
  }

  /// Pastes `text` wherever focus is now: a voice command's `type` step,
  /// after its earlier steps may have brought another app forward
  /// (`InjectorProtocol.insertAtFocus`). The press's pinned target is left as
  /// it is, so nothing here can race the next press pinning its own. Answers
  /// as `replaceSelection` does.
  public func typeText(_ text: String) async throws -> PipelinePhase {
    try await pasteResult { try await injector.insertAtFocus(text) }
  }

  /// The phase `paste` ends in — `.pasted`, else what `pasteOutcome` makes of
  /// its error — for the two pastes outside a dictation. Throws only on cancellation.
  private func pasteResult(of paste: () async throws -> Void) async throws -> PipelinePhase {
    do {
      try await paste()
      return .pasted
    } catch {
      if error is CancellationError || Task.isCancelled { throw CancellationError() }
      return Self.pasteOutcome(error)
    }
  }

  /// The paste, answering how it ended for the log (`DictationLog.Entry.outcome`).
  /// `security` is the verdict the release path read once for this press —
  /// not `press?.resolved?.targetSecurity`, which a read that never landed
  /// leaves nil and so reads as an ordinary field. `press` supplies the
  /// separator's caret context and is whose failure gets logged.
  private func inject(_ text: String, security: TargetSecurity, press: PressContext?) async -> PipelinePhase {
    setPhase(.injecting, for: press)
    do {
      // A password field's words are pasted like any others, but if they end
      // up left on the clipboard instead they are left as the secret they are
      // — and so may a field the read couldn't vouch for (`TargetSecurity`).
      let insertion = press?.insertion
      try await injector.insert(
        insertion?.following.fitting(text, replacing: insertion?.context?.selectedText) ?? text,
        after: insertion?.context?.priorText,
        windowTitle: insertion?.context?.windowTitle,
        security: security
      )
      // A cancel() that landed in insert's final, non-cancellable stretch
      // (after its last checkCancellation) already set .cancelled — leave the
      // claimed phase alone rather than repainting it as .pasted.
      if Task.isCancelled {
        return .cancelled
      }
      // The paste landed — show the quiet "pasted" notice (the mirror of the
      // "copied" notice below) rather than snapping straight back to idle.
      setPhase(.pasted, for: press)
      return .pasted
    } catch {
      // A cancel() landed mid-paste: it already set .cancelled (the injector
      // bails via its checkCancellation). Leave the claimed phase alone —
      // including on a late non-cancellation error — rather than relabeling
      // the user's cancel as a failure.
      // An injector can also throw CancellationError without this task being
      // cancelled. Treat that as a failure, like awaitUpload does: nobody has
      // claimed .cancelled, so returning here would strand .injecting forever.
      if Task.isCancelled {
        return .cancelled
      }
      let phase = Self.pasteOutcome(error)
      setPhase(phase, for: press)
      return phase
    }
  }
}
