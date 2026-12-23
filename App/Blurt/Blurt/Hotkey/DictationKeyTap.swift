import BlurtEngine
import CoreGraphics
import os

/// Drives the lone-modifier dictation triggers from a `CGEventTap`.
///
/// Watches `flagsChanged` for every trigger modifier given an action (e.g. right ⌘,
/// keycode 54, dictating and left ⌥ reading aloud), each under its own
/// tap/hold mode — `TriggerKeyBindings`, to detect down/up, and
/// `keyDown` for any *other* key, or a mouse-button down, to spot a modifier
/// combo (⌘C, ⌘V, ⌘-click…) or an Escape cancel. The per-event decision lives in the
/// engine — `DictationKeyRouter` (keycode relevance, down/up edge dedup, Escape
/// routing) over `DictationKeyGate` (tap/hold semantics) — so this type only
/// reduces each `CGEvent` to a router event and owns the tap lifecycle.
///
/// Unlike the old chord trigger, this **swallows nothing**: a lone modifier
/// types nothing into the focused app, and combos must pass through so normal
/// shortcuts keep working. That includes the Escape cancel — cancelling a
/// dictation does *not* consume the keystroke, so Escape still reaches whatever
/// is focused. Making it exclusive would mean an active tap, which the paragraph
/// below rules out. The tap is therefore created `.listenOnly` — an
/// active (`.defaultTap`) tap would make macOS synchronously wait on this
/// process before delivering every keystroke system-wide, so any main-thread
/// stall in Blurt would add typing latency in *other* apps.
///
/// Main-actor (via the app target's default isolation) because everything here
/// already runs on the main thread: the tap's run-loop source is added to the
/// main run loop (`ensureRunning`), so the C callback fires there, and the
/// coordinator/UITest entry points are main-actor. Isolation lets the compiler
/// prove single-threaded access to the router state instead of guarding it with
/// a hand-held lock.
final class DictationKeyTap {
  private static let logger = HostIdentity.current.logger("DictationKeyTap")

  /// A press started a dictation; carries the trigger key that fired.
  private let onStart: @MainActor (TriggerKey) -> Void
  /// Notes the first right ⌃ press, which unlocks it on the Keys tab.
  private let rightControlAvailability = RightControlAvailability()
  private let onStop: @MainActor () -> Void
  private let onCancel: @MainActor () -> Void
  /// A tap latched the recording on. Dictation ignores it (the recording just
  /// keeps going); read-aloud's router reads it as "that was a tap, not a hold".
  private let onLatch: @MainActor () -> Void
  /// Fired when a *state-recovery* reset (disabled-tap recovery, trigger
  /// rebinding) discards a live gate state: the key events that would have ended
  /// that dictation can no longer arrive, so the owner must end the capture —
  /// otherwise the session sits in `.recording` until the auto-release cap
  /// pastes an unprompted transcript. Distinct from `onCancel` (a user-intent
  /// cancel from the gate): recovery must only cancel a live *recording*, never
  /// a transcript already in flight — see `DictationSession.cancelRecording`.
  private let onRecordingDiscarded: @MainActor () -> Void

  /// The engine-side event router (keycode relevance, down/up edge dedup, and
  /// the gate's tap/hold state machine — all unit-tested in BlurtEngine).
  /// Seeded from the persisted binding in `init` — see the note there.
  private var router: DictationKeyRouter

  /// The router's `.discard` — a bare Escape: stop whatever
  /// is in flight (the read-aloud router's `escape()`), which a combo's
  /// `onCancel` would not all reach.
  private let onEscape: @MainActor () -> Void
  /// The router's `inFlight` (`DictationKeyRouter.handle`).
  private let isBusy: @MainActor () -> Bool

  /// Monotonic reference; per-event timestamps are `reference.duration(to: now)`.
  private let reference = ContinuousClock.now

  /// Keeps the `tapCreate`-failure log to once per process: the install retry
  /// rides the lifetime permission poll, so a persistently failing create
  /// would otherwise log the same error every tick, forever. The retry itself
  /// stays silent.
  private var hasLoggedInstallFailure = false

  /// `nonisolated(unsafe)` so the nonisolated `deinit` can read it: written only
  /// in `ensureRunning()` on the main actor, and the last release of an
  /// `AppCoordinator`-owned object happens on the main actor too, so the deinit
  /// read never overlaps a write.
  nonisolated(unsafe) private var tap: CFMachPort?

  /// Whether the `CGEventTap` has been created — false until `ensureRunning()`
  /// first succeeds. `AppCoordinator.retryKeyTapInstallIfNeeded` polls this so a
  /// failed install (see `ensureRunning`) is retried instead of staying dead
  /// until relaunch.
  var isInstalled: Bool { unsafe tap != nil }

  /// The trigger key that owns the router's gate, if any.
  private var activeKey: TriggerKey? { router.activeKeyCode.flatMap(TriggerKey.init(rawValue:)) }

  #if UITEST_HOOKS
    /// Between `simulatePressForTesting()` and its release: clicks don't cancel.
    private var isSimulatingPress = false
  #endif

  init(
    onStart: @escaping @MainActor (TriggerKey) -> Void,
    onStop: @escaping @MainActor () -> Void,
    onCancel: @escaping @MainActor () -> Void,
    onLatch: @escaping @MainActor () -> Void,
    onRecordingDiscarded: @escaping @MainActor () -> Void,
    onEscape: @escaping @MainActor () -> Void,
    isBusy: @escaping @MainActor () -> Bool
  ) {
    self.onStart = onStart
    self.onStop = onStop
    self.onCancel = onCancel
    self.onLatch = onLatch
    self.onRecordingDiscarded = onRecordingDiscarded
    self.onEscape = onEscape
    self.isBusy = isBusy
    // Every half of the binding comes from its store, not a hard-coded
    // `.rightCommand` / `.tapOrHold`: `fromPersisted` owns the unset default, and
    // restating it here is the same mistake `ObservedKeyBindings` and `KeysSettingsTab`
    // were each corrected away from — the tap would name the old key while the
    // picker, ready screen, and menu bar all named the new one. `refreshBinding()`
    // re-reads this, but nothing enforces that it runs before the first event.
    let bindings = TriggerKeyBindings()
    self.router = DictationKeyRouter(keys: Self.boundKeyCodes(bindings), activation: bindings.activation)
  }

  /// Every key that does something (dictate, read aloud, ask), by keycode.
  private static func boundKeyCodes(_ bindings: TriggerKeyBindings) -> Set<Int> {
    Set(bindings.enabledKeys.map(\.keyCode))
  }

  /// Idempotent. Creates and enables the tap if needed and syncs the binding.
  /// Returns false when the tap can't be created yet (process not Accessibility
  /// trusted) so the caller can retry once permissions land.
  @discardableResult
  func ensureRunning() -> Bool {
    refreshBinding()
    #if UITEST_HOOKS
      // Under UI testing no real tap is made: the suite drives this gate
      // through `simulatePressForTesting`, and `CGEvent.tapCreate` for key
      // events without Input Monitoring raises macOS's "Keystroke Receiving"
      // prompt — which opened over Settings at launch and covered its
      // Connect… button in the first test of every CI run (PR #451's
      // screenshot). The binding above is all the simulated presses need.
      if UITestMode.isActive {
        return false
      }
    #endif
    if let existingTap = unsafe tap {
      CGEvent.tapEnable(tap: existingTap, enable: true)
      return true
    }
    // Mouse-button downs too: a modifier held through a click is a
    // modifier-click (⌘-click a link, ⌥-click in Finder), which must cancel the
    // press rather than read as a lone tap of the trigger. Listen-only, so
    // clicks pass through untouched.
    let mask =
      (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.flagsChanged.rawValue)
      | (1 << CGEventType.leftMouseDown.rawValue) | (1 << CGEventType.rightMouseDown.rawValue)
      | (1 << CGEventType.otherMouseDown.rawValue)
    guard
      let created = unsafe CGEvent.tapCreate(
        tap: .cgSessionEventTap,
        place: .headInsertEventTap,
        options: .listenOnly,
        eventsOfInterest: CGEventMask(mask),
        callback: dictationTapCallback,
        userInfo: Unmanaged.passUnretained(self).toOpaque()
      )
    else {
      if !hasLoggedInstallFailure {
        hasLoggedInstallFailure = true
        Self.logger.error("CGEvent.tapCreate failed — input not yet trusted")
      }
      return false
    }
    unsafe tap = created
    let runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, created, 0)
    // The main run loop, deliberately: it makes this whole class single-threaded
    // (see the main-actor note above) — the callback below relies on it.
    CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
    CGEvent.tapEnable(tap: created, enable: true)
    Self.logger.info("dictation key tap installed")
    return true
  }

  /// Discard stale gate state after the session reached a terminal phase, so the
  /// user's next trigger press isn't swallowed.
  ///
  /// A dictation can end *without* a key event ending it: the auto-release cap
  /// fires on a long hold, or the press is refused (no API key) / fails (no input
  /// device). The gate is then left `.latched` — or `.armed`, which a quick release
  /// promotes to `.latched` — and nothing can clear it, because
  /// `DictationKeyGate.modifierDown` from `.latched` returns `.none` (so the next
  /// tap starts nothing) and the `modifierUp` after it returns `.stop`, which
  /// no-ops on an already-terminal session. The user gets one completely dead
  /// press: no pill, no chime, nothing — and if that press was a hold, a whole
  /// utterance spoken into a session that never started.
  ///
  /// Resets unconditionally, unlike the disabled-tap recovery above. That guard
  /// exists to preserve a *live* recording whose key events were dropped; here the
  /// dictation is already over, so there is no state worth keeping even if the
  /// trigger is still physically held — a later key-up just finds
  /// `modifierIsDown == false` and routes to `.none`.
  ///
  /// Acts on `reset()`'s discarded-recording result the same way `refreshBinding`
  /// does. In the stale case the session is already terminal, so the
  /// `cancelRecording` is a no-op. It matters for the one residual race: `render`
  /// consumes `phaseStream()` asynchronously, so if that loop falls behind,
  /// dictation N's terminal phase can arrive *after* the gate has armed for
  /// dictation N+1 — the reset then clears N+1's live state, its key-up routes to
  /// `.none`, and the recording would otherwise run to the ~1195 s auto-release cap.
  /// Cancelling it turns a silent twenty-minute hang into a clean stop.
  ///
  /// A no-op in every normal flow, where the gate is already idle by the time a
  /// terminal phase lands.
  func syncAfterTerminalPhase() {
    if router.reset() { onRecordingDiscarded() }
  }

  /// Clear the gate after a read-aloud that ended on its own (see
  /// `SelectionSpeechRouting`). Unlike `syncAfterTerminalPhase`, this reports
  /// nothing: the latch belonged to a read, not a recording, so there is no
  /// capture to discard.
  func resetGate() {
    _ = router.reset()
  }

  /// Re-read the trigger keys and their mode into the router. Call after the
  /// user changes any of them in the Keys tab. The router's reset reports a discarded live
  /// recording: rebinding mid-dictation means the old key's up-event will never
  /// match, so the capture must be cancelled, not left to run out the
  /// auto-release cap.
  func refreshBinding() {
    let bindings = TriggerKeyBindings()
    if router.rebind(keys: Self.boundKeyCodes(bindings), activation: bindings.activation) {
      onRecordingDiscarded()
    }
  }

  /// Callback entry point (always on the main thread — the tap's source lives on
  /// the main run loop). Swallows nothing: the tap is listen-only, so events are
  /// delivered regardless of what happens here. Internal rather than private
  /// only because the file-scope C callback below has to reach it.
  func handle(type: CGEventType, event: CGEvent) {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
      if let existingTap = unsafe tap { CGEvent.tapEnable(tap: existingTap, enable: true) }
      // Events may have been dropped while the tap was down. Whether the gate's
      // state survives that is the router's call (and unit-tested there); the only
      // part that has to happen here is the CoreGraphics read of which modifiers
      // are physically held right now.
      let held = CGEventSource.flagsState(.combinedSessionState).rawValue
      if router.recoverFromDroppedEvents(heldFlags: held) {
        onRecordingDiscarded()
      }
      return
    }

    if type == .flagsChanged, !rightControlAvailability.isSeen,
      event.getIntegerValueField(.keyboardEventKeycode) == TriggerKey.rightControl.keyCode
    {
      rightControlAvailability.markSeen()
    }

    guard let routed = routerEvent(type: type, event: event) else {
      return
    }
    let now = reference.duration(to: ContinuousClock.now)
    dispatch(router.handle(routed, at: now, inFlight: isBusy))
  }

  /// Reduces a `CGEvent` to the router's CoreGraphics-free event shape, or nil
  /// for event types the trigger doesn't care about.
  private func routerEvent(type: CGEventType, event: CGEvent) -> DictationKeyRouter.Event? {
    let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
    switch type {
    case .flagsChanged:
      return .fromFlags(keyCode: keyCode, rawFlags: event.flags.rawValue)

    case .keyDown:
      return .fromKeyDown(
        keyCode: keyCode,
        isAutorepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0,
        rawFlags: event.flags.rawValue
      )

    case .leftMouseDown, .rightMouseDown, .otherMouseDown:
      #if UITEST_HOOKS
        // A simulated press is "held" while the test clicks the harness's
        // release button; that click isn't a modifier-click.
        if isSimulatingPress {
          return nil
        }
      #endif
      return .pointerDown

    default:
      return nil
    }
  }

  private func dispatch(_ action: DictationKeyGate.Action) {
    switch action {
    // `.start` only follows a trigger's down edge, which made it the active key.
    case .start:
      guard let activeKey else {
        assertionFailure(".start with no active trigger key")
        return
      }
      onStart(activeKey)

    case .stop:
      onStop()

    case .cancel:
      onCancel()

    case .discard:
      onEscape()

    case .latch:
      onLatch()

    case .ignore:
      break
    }
  }

  #if UITEST_HOOKS
    /// Test seam: drive the real gate + callback dispatch for a synthetic
    /// lone-modifier press of `key` (the bound key unless given), bypassing the
    /// `CGEventTap` (whose creation needs Accessibility trust an automated run
    /// doesn't have). Pairs with `simulateReleaseForTesting` to run the same
    /// press→release path a real keypress would — used by the UI tests, for
    /// every trigger key and action, and by the leak exercise
    /// (`scripts/leaks.sh`) so the DictationKeyTap → DictationKeyGate →
    /// onStart/onStop object graph is covered, not just the session the
    /// coordinator drives directly. A key that does nothing (Off) isn't
    /// watched, so its press starts nothing, as a real one wouldn't.
    func simulatePressForTesting(_ key: TriggerKey? = nil) {
      // No reset first: a press over a latched recording (a tapped ask's or
      // dictation's second tap) must reach the gate as a real one would.
      isSimulatingPress = true
      let keyCode = (key ?? TriggerKeyStore().triggerKey).keyCode
      dispatch(router.handle(.flagsChanged(keyCode: keyCode, triggerFlagIsOn: true), at: .seconds(0)))
    }

    /// Completes the synthetic cycle: as a hold (past the threshold, so the
    /// gate emits `.stop`) or a tap (`.latch` under tap-or-hold).
    func simulateReleaseForTesting(_ key: TriggerKey? = nil, asTap: Bool = false) {
      isSimulatingPress = false
      let keyCode = (key ?? TriggerKeyStore().triggerKey).keyCode
      dispatch(
        router.handle(
          .flagsChanged(keyCode: keyCode, triggerFlagIsOn: false), at: asTap ? .milliseconds(100) : .seconds(2)
        )
      )
    }
  #endif

  deinit {
    // The callback holds `self` unretained (`Unmanaged.passUnretained` in
    // `userInfo`), so the tap must not outlive this object: disable it and
    // invalidate the mach port (which also tears down its run-loop source)
    // before the pointer dangles. AppCoordinator keeps the tap app-lifetime
    // today, so this is a guard against a future re-composition, not a path
    // that runs in production.
    if let existingTap = unsafe tap {
      CGEvent.tapEnable(tap: existingTap, enable: false)
      CFMachPortInvalidate(existingTap)
    }
  }
}

/// Top-level (non-capturing) C callback. The tap object is passed unretained via
/// `userInfo`; AppCoordinator owns it for the app's lifetime (and `deinit`
/// invalidates the tap before the pointer could dangle). The tap is listen-only,
/// so the returned event is ignored by the system — pass it back unchanged.
/// `nonisolated` opts out of the module's MainActor default: an isolated
/// function can't convert to the `CGEventTapCallBack` C function pointer — the
/// main-thread guarantee is instead asserted inside via `assumeIsolated`.
nonisolated private func dictationTapCallback(
  _: CGEventTapProxy,
  type: CGEventType,
  event: CGEvent,
  userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
  guard let pointer = unsafe userInfo else {
    return unsafe Unmanaged.passUnretained(event)
  }
  // Resolve the unretained pointer out here: DictationKeyTap is MainActor and
  // therefore Sendable, so the reference crosses into the closure cleanly.
  let monitor = unsafe Unmanaged<DictationKeyTap>.fromOpaque(pointer).takeUnretainedValue()
  // The tap's run-loop source is on the main run loop (see ensureRunning), so
  // this always fires on the main thread; assumeIsolated turns that load-bearing
  // assumption into a checked precondition instead of a silent data race. The
  // closure runs synchronously right here, so handing it the non-Sendable event
  // is safe — spelled `nonisolated(unsafe)` because region-isolation analysis
  // can't see that the call never leaves this thread.
  nonisolated(unsafe) let unsafeEvent = event
  MainActor.assumeIsolated {
    unsafe monitor.handle(type: type, event: unsafeEvent)
  }
  return unsafe Unmanaged.passUnretained(event)
}
