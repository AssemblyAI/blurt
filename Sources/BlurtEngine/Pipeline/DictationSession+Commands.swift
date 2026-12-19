// mutate-not-target: The actor's command queue coordinates cancellation across tasks. Its ordering depends on scheduling.
public import Foundation
import Synchronization

extension DictationSession {
  /// One host-initiated pipeline command, for `submit(_:)`. Mirrors the
  /// async methods, with style selection also ordered here.
  /// `pressHandingBack` is `press(handingBack: true)`: the same dictation, whose
  /// transcript ends the run as `.handedBack` rather than being pasted.
  public enum Command: Sendable, Equatable {
    /// `key` is the trigger key that pressed, whose style the dictation is made
    /// with (`PressStyle`); nil for the main window's selection. Carried on the
    /// command so the style rides this one press in submission order.
    case press(key: TriggerKey? = nil)
    case pressHandingBack(key: TriggerKey? = nil)
    /// A press from outside Blurt (`DictationLink`), made in the style `id`
    /// names as if a trigger key mapped to it had pressed.
    case pressInStyle(id: String)
    case release
    case cancel
    case cancelRecording
  }

  enum Submission: Sendable {
    case command(Command)
    case forgetRecent(UUID)
  }

  /// Set synchronously by either entry point — `cancel()` or `submit(.cancel)` —
  /// before taking a queue turn, so a cancel arriving while a queued release
  /// hasn't yet claimed `.transcribing` deterministically wins: `performRelease`
  /// consumes the request after its `mic.stop()`, before any pipeline is spawned.
  /// (A release that already claimed `.transcribing` is handled by `cancel()`'s
  /// synchronous path instead.) `performCancel` clears it whether or not it was
  /// consumed early, and `performPress` consumes it before claiming `.recording`
  /// so a cancel during the mic bring-up never yields a phantom recording.
  ///
  /// Internal, like `pipelineTask` and `autoReleaseTask`, because the moment the
  /// request is recorded is otherwise unobservable: a test landing a cancel
  /// against an in-flight press has to know it was recorded before it releases
  /// that press, and the alternative — draining a fixed number of `Task.yield()`s
  /// and hoping — is a budget that drains the calling task, not this actor.
  nonisolated var cancelRequested: Bool {
    get { cancelState.withLock { $0.requested } }
    set { cancelState.withLock { $0.requested = newValue } }
  }

  /// Handle to the press currently on the command queue, so a cancel can
  /// **preempt** the mic bring-up rather than queue behind it — the same
  /// treatment `pipelineTask` already gives `.transcribing`/`.injecting`.
  /// `MicCapture.start()` can hold for seconds on a Bluetooth route, and
  /// `MicLiveness.waitUntilLive` already returns early on task cancellation, so
  /// cancelling this handle unblocks it at once.
  ///
  /// Beside `requested` under the same lock, and for the same reason: reachable
  /// from `nonisolated` `submit(_:)`, whose whole job is to act without waiting
  /// for a turn on an actor the in-flight press is holding.
  nonisolated var inFlightPress: Task<Void, Never>? {
    get { cancelState.withLock { $0.press } }
    set { cancelState.withLock { $0.press = newValue } }
  }

  /// Synchronous, fire-and-forget command submission for callback-shaped hosts
  /// (an event tap, a UI action) that can't `await` — and, crucially, can't
  /// spawn a `Task` per callback without losing ordering: independently created
  /// tasks carry no FIFO guarantee, so a recovery cancel could overtake the
  /// press it was meant to cancel, no-op on a still-idle session, and strand
  /// the eventual recording with no key-up ever arriving. Commands submitted
  /// from one thread run in exactly the order they were submitted (they feed a
  /// single serial consumer — see `init`). Hosts that can `await` may call the
  /// async methods directly instead; the two styles hit the same serial queue.
  nonisolated public func submit(_ command: Command) {
    // A cancel acts *now*, not when its turn comes up. The consumer below is
    // serial by design, so a `.cancel` submitted during a press waits for that
    // press to finish before `cancel()` even runs — and since `MicCapture.start()`
    // holds until the mic is delivering audio, on a Bluetooth route that is
    // seconds of an Escape that appears to do nothing. Recording the intent and
    // preempting the press here is what `cancel()` does for a live pipeline;
    // this gives the submitted door the same reach. The command is still yielded
    // in order, and still executes in order — `performCancel` is idempotent
    // against a cancel already consumed.
    if command == .cancel { requestCancel() }
    commandFeed.yield(.command(command))
  }

  // periphery:ignore - called by the iPhone's DictationCoordinator, which the Mac scan doesn't index.
  /// Remove this entry from the history used by subsequent submitted presses.
  /// The host submits this synchronously when deleting the matching saved ID.
  nonisolated public func forgetRecent(_ id: UUID) {
    commandFeed.yield(.forgetRecent(id))
  }

  func consume(_ submission: Submission) async {
    switch submission {
    case .command(let command):
      await run(command)

    case .forgetRecent(let id):
      recentDictations.forget(id)
    }
  }

  /// Executes one submitted command by delegating to the public method it
  /// mirrors, so `submit` and direct calls share every guard and race rule.
  func run(_ command: Command) async {
    switch command {
    case .press(let key):
      await press(key: key)

    case .pressHandingBack(let key):
      await press(handingBack: true, key: key)

    case .pressInStyle(let id):
      await press(handingBack: false, source: .style(id: id))

    case .release:
      await release()

    case .cancel:
      await cancel()

    case .cancelRecording:
      await cancelRecording()
    }
  }

  /// Records the cancel intent and preempts an in-flight press, synchronously
  /// and from any isolation. The one place both doors funnel through, so
  /// `submit(.cancel)` and `cancel()` can't drift apart.
  nonisolated func requestCancel() {
    let press = cancelState.withLock { state -> Task<Void, Never>? in
      state.requested = true
      return state.press
    }
    press?.cancel()
  }

  /// Drops the press handle if it is still `task`'s — a later press may already
  /// have claimed the slot, and clearing that one would let its bring-up run
  /// un-cancellable.
  nonisolated func clearInFlightPress(_ task: Task<Void, Never>) {
    cancelState.withLock { if $0.press == task { $0.press = nil } }
  }

  /// Abandons the dictation in progress, whatever phase it has reached.
  public func cancel() async {
    // A cancel that lands once `.transcribing` is claimed — while the release
    // is still inside mic.stop(), or later with the transcribe→inject task in
    // flight — tears the pipeline down (a nil or finished handle is a no-op)
    // and claims the phase, so neither the release (which re-checks the phase
    // after mic.stop()) nor the cancelled pipeline can overwrite it back to
    // .idle. Synchronous (no suspension), so it acts immediately rather than
    // queueing behind the pipeline's progress.
    if phase == .transcribing || phase == .injecting {
      // Cancel but keep the handle so `awaitPipeline()` can join the cancelled task.
      pipelineTask?.cancel()
      // The cancel is honored right here, so spend the request a submitted
      // cancel recorded on its way in. Left set, it would cancel the next press
      // during its mic bring-up. A release still inside `mic.stop()` bails
      // regardless, on the phase this claims (`cancelWonRelease`).
      cancelRequested = false
      // `setPhase(.cancelled)` also abandons the request, which cancelling the
      // pipeline alone would not: awaiting a `Task`'s value is not
      // cancellation-aware, so the upload would finish and transcribe a
      // dictation the user dismissed.
      setPhase(.cancelled)
      return
    }
    // `.connecting` gets the same treatment, for the same reason: it is in-flight
    // work with a handle to cancel. The press is suspended inside
    // `MicCapture.start()`'s liveness wait, which honors task cancellation and
    // returns at once — so this unblocks a bring-up that could otherwise hold for
    // `MicLiveness.bluetoothTimeout`. `start()` tears the recorder down and throws
    // `CancellationError`, which `performPress` maps to `.cancelled` — already
    // claimed here, so the pill answers the Escape immediately.
    if phase == .connecting {
      requestCancel()
      setPhase(.cancelled)
      return
    }
    // Record the intent before taking a queue turn: a release queued ahead of
    // our turn consumes it the moment its mic.stop() returns (no pipeline is
    // ever spawned), and a press ahead in the queue is followed by our own
    // turn, which ends the freshly started recording. Either way the cancel is
    // honored in arrival order, never dropped.
    requestCancel()
    await enqueue { await self.performCancel() }
  }

  private func performCancel() async {
    // Our turn is the cancel — clear the request whether or not an earlier
    // release already consumed it.
    cancelRequested = false
    guard phase == .recording else {
      return
    }
    await stopAndCancel()
  }

  /// Cancels only a live *recording* — the narrow cancel for synthetic,
  /// state-recovery callers (the event tap's disabled-tap recovery and trigger
  /// rebinding), whose intent is "the key events ending this capture may be
  /// lost". Unlike `cancel()`, it never tears down a `.transcribing`/`.injecting`
  /// pipeline and never preempts a queued release: reaching this op's turn with
  /// the capture already ended (or ending) means a release happened
  /// legitimately (e.g. the auto-release cap fired while the gate was still
  /// latched), and discarding that transcript would lose the user's words.
  public func cancelRecording() async {
    await enqueue { await self.performCancelRecording() }
  }

  private func performCancelRecording() async {
    guard phase == .recording else {
      return
    }
    await stopAndCancel()
  }

  /// Shared tail of the cancel ops once the guards agree there is a live
  /// recording to tear down.
  func stopAndCancel() async {
    await discardCapture()
    setPhase(.cancelled)
  }

  /// Ends a live recording without keeping its audio: the auto-release timer,
  /// the request and the mic, in that order, leaving the phase to the caller —
  /// `.cancelled` for a cancel, `.failed` for a request that died mid-recording
  /// (`+EarlyFailure`).
  func discardCapture() async {
    cancelAutoRelease()
    // Before the mic teardown, not after: `cancelCapture()` finishes the frame
    // stream, and a still-live upload would read that as "the utterance ended",
    // write its config part and transcribe audio the user just discarded.
    cancelUpload()
    do {
      // `cancelCapture`, not `stop`: the audio is being thrown away, so
      // preserving it (the Bluetooth tail linger) is not worth delaying the
      // user's cancel for.
      try await mic.cancelCapture()
    } catch {
      // Stays out of the UI: the user asked for nothing to happen, and a cancel
      // must not flash red (same rule as `performRelease`'s "a cancel wins over
      // surfacing the audio error"). But a mic teardown that genuinely failed was
      // reported nowhere at all, which made a recorder stuck mid-cancel
      // indistinguishable from a clean one. Record it for developer mode without
      // touching the phase — the log is exactly the channel for a fault the user
      // shouldn't be shown.
      seams.logFailure(.audioCaptureFailed(underlying: error), capturedContext)
    }
  }
}
