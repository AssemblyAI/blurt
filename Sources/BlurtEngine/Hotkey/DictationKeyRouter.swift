/// Routes raw trigger-key events into `DictationKeyGate` and owns the four
/// decisions that would otherwise sit untested in the app's event-tap shim:
///
/// - **Edge dedup.** `flagsChanged` deliveries re-report the bound key's flag
///   bit whether or not it changed, so the router tracks the modifier's current
///   physical state and only a genuine down/up *edge* reaches the gate —
///   repeated same-state deliveries must not double-fire a dictation.
/// - **Relevance.** Only the bound keycodes' flag changes drive the modifier;
///   a `keyDown` for any *other* key marks a combo (e.g. ⌘C over the held
///   trigger), and a trigger's own keycode never counts as a combo. With more
///   than one trigger bound, the one whose press left the gate idle owns it
///   (`activeKeyCode`) until the gate is idle and that key is up again; the
///   others are ignored meanwhile, so two triggers never interleave.
/// - **Cancel.** A bare, non-repeating Escape (`Event.fromKeyDown`) is
///   not a combo but a discard: it resets the router and reports `.discard` whenever
///   anything is in flight, including the transcribe/inject window and a job or
///   spoken answer the gate has already forgotten about (`Event.escapeDown`).
///   "Bare" allows for the trigger held under it, whose own ⌘ or ⌥ would
///   otherwise make every Escape over a held press a shortcut. The host
///   decides what that cancel stops. A repeat is an ordinary key, as every
///   other `keyDown` is.
/// - **Dropped-event recovery.** After the host's tap is disabled and re-enabled,
///   whether the gate's state survives depends on the trigger still being held —
///   see `recoverFromDroppedEvents(heldFlags:)`.
///
/// Like the gate, the router reads no clock — callers pass monotonic timestamps
/// — so every decision is deterministic and unit-testable. The app-side
/// `DictationKeyTap` reduces each `CGEvent` to an `Event` and forwards it here.
public struct DictationKeyRouter: Sendable {
  /// A keyboard event reduced to exactly what the routing decision needs, so
  /// the router never touches `CGEvent`/`CGEventFlags` types.
  public enum Event: Sendable, Equatable {
    /// A `flagsChanged` delivery: the keycode it reports and whether that
    /// key's device-dependent flag bit is set in the event's flags (see
    /// `TriggerKey.deviceModifierMask`).
    case flagsChanged(keyCode: Int, triggerFlagIsOn: Bool)
    /// A `keyDown` for `keyCode`.
    case keyDown(keyCode: Int)
    /// A mouse button went down. A modifier held through a click is a
    /// modifier-click (⌘-click a link, ⌥-click in Finder), not a lone press, so
    /// it cancels the press exactly as another key would.
    case pointerDown
    /// A non-repeating Escape, with the event's raw
    /// `CGEventFlags`. Whether it is bare — no ⌘, ⌥, ⌃ or ⇧ beyond the held
    /// trigger's own — is the router's call, since only the router knows which
    /// trigger is held.
    case escapeDown(rawFlags: UInt64)

    /// Any of ⌘, ⌥, ⌃ and ⇧: what makes an Escape a shortcut.
    static let modifierMask =
      TriggerKey.commandFlag | TriggerKey.optionFlag | TriggerKey.controlFlag | TriggerKey.shiftFlag

    /// A `flagsChanged` delivery from its keycode and the event's raw
    /// `CGEventFlags`: down when the flags hold *that* key's device bit — so
    /// every trigger key reads correctly, not only the bound one.
    public static func fromFlags(keyCode: Int, rawFlags: UInt64) -> Self {
      let isOn = TriggerKey(rawValue: keyCode).map { rawFlags & $0.deviceModifierMask != 0 } ?? false
      return .flagsChanged(keyCode: keyCode, triggerFlagIsOn: isOn)
    }

    /// A `keyDown` delivery: an Escape candidate, or any other key. A held
    /// Escape's repeats are ordinary keys, so holding it down cancels once. The
    /// rest is read lazily: this runs for every key typed anywhere on the system.
    public static func fromKeyDown(
      keyCode: Int,
      isAutorepeat: @autoclosure () -> Bool,
      rawFlags: @autoclosure () -> UInt64
    ) -> Self {
      guard keyCode == DictationKeyRouter.escapeKeyCode, !isAutorepeat() else {
        return .keyDown(keyCode: keyCode)
      }
      return .escapeDown(rawFlags: rawFlags())
    }
  }

  /// Escape's macOS virtual keycode — the cancel key, not a bindable trigger, so
  /// it's a router constant rather than a `TriggerKey` case.
  public static let escapeKeyCode = 53

  /// Each watched trigger's virtual keycode (`TriggerKey.keyCode`). Every one
  /// is pressed under the gate's one activation mode (`TriggerActivationStore`
  /// keeps one for all keys).
  private(set) var keys: Set<Int>

  /// The trigger that owns the gate — the one whose press started the current
  /// dictation — or nil while the gate is idle and no trigger is held. The host
  /// reads it on `.start` to know which key fired.
  public private(set) var activeKeyCode: Int?

  private var gate: DictationKeyGate
  /// The active modifier's current physical state, so repeated `flagsChanged`
  /// deliveries with an unchanged bit don't re-fire the gate.
  private var modifierIsDown = false
  /// A trigger still held when `reset()` cleared the router — a discard, a
  /// dictation ending under the held key, a rebind. Its re-reported down bit
  /// and its release belong to the press that was reset, so both are ignored
  /// until it is let go: read as a fresh edge, the re-report would start a
  /// dictation right after the one the reset ended.
  private var heldThroughReset: Int?

  /// The trigger physically down: the active one, or one a reset left held.
  private var heldTrigger: Int? { modifierIsDown ? activeKeyCode : heldThroughReset }

  /// The triggers `keys`, every one pressed under `activation`.
  public init(keys: Set<Int>, activation: TriggerActivation = .tapOrHold, holdThreshold: Duration = .seconds(1)) {
    self.keys = keys
    self.gate = DictationKeyGate(holdThreshold: holdThreshold, activation: activation)
  }

  /// Feeds one event through the relevance/edge filters into the gate and
  /// returns its decision.
  ///
  /// `inFlight` is asked only of a bare `.escapeDown` with the gate idle:
  /// whether the host has anything under way the gate can't see — a dictation
  /// past its recording, a request, a job, a read.
  public mutating func handle(
    _ event: Event, at now: Duration, inFlight: () -> Bool = { false }
  ) -> DictationKeyGate.Action {
    switch event {
    case let .flagsChanged(keyCode, triggerFlagIsOn):
      return flagsChanged(keyCode, isOn: triggerFlagIsOn, at: now)

    case .keyDown(let keyCode):
      return keys.contains(keyCode) ? .ignore : gate.otherKeyDown()

    case .pointerDown:
      return gate.otherKeyDown()

    case .escapeDown(let rawFlags):
      // Only with something live or in flight: the tap is listen-only and sees
      // every Escape typed anywhere. A shortcut is an ordinary key.
      guard isBareEscape(rawFlags), !gate.isIdle || inFlight() else {
        return gate.otherKeyDown()
      }
      reset()
      return .discard
    }
  }

  /// A trigger's flag delivery: only a genuine down/up edge of the key that
  /// owns the router (or of any trigger, with none owning it) reaches the gate.
  private mutating func flagsChanged(_ keyCode: Int, isOn triggerFlagIsOn: Bool, at now: Duration)
    -> DictationKeyGate.Action
  {
    if keyCode == heldThroughReset {
      if !triggerFlagIsOn { heldThroughReset = nil }
      return .ignore
    }
    guard keys.contains(keyCode), (activeKeyCode ?? keyCode) == keyCode else {
      return .ignore
    }
    if triggerFlagIsOn, !modifierIsDown {
      modifierIsDown = true
      activeKeyCode = keyCode
      return gate.modifierDown(at: now)
    }
    if !triggerFlagIsOn, modifierIsDown {
      modifierIsDown = false
      let action = gate.modifierUp(at: now)
      if gate.isIdle { activeKeyCode = nil }
      return action
    }
    return .ignore
  }

  /// Whether an Escape's flags hold no ⌘, ⌥, ⌃ or ⇧ beyond the held trigger's
  /// own: an Escape pressed over a held right ⌘ carries `maskCommand`, and is
  /// still the cancel. The trigger's twin held as well (both ⌘s) is a shortcut
  /// again, as is any other modifier — ⌥⌘Esc stays Force Quit.
  private func isBareEscape(_ rawFlags: UInt64) -> Bool {
    var shortcut = rawFlags & Event.modifierMask
    if let held = heldTrigger.flatMap(TriggerKey.init(rawValue:)),
      rawFlags & held.twinDeviceMask == held.deviceModifierMask
    {
      shortcut &= ~held.sharedModifierMask
    }
    return shortcut == 0
  }

  /// Rebinds the triggers — which keys, and the one mode they're all pressed
  /// under, the two halves of the binding Settings can change — and resets
  /// only when the change touches what the gate is tracking: the active key
  /// unbound (its up-event can no longer match) or the mode changed under a
  /// live press (it would resolve under the old one). Turning another key on or
  /// off keeps the state, so a recording latched while Settings is open
  /// survives it. Returns whether a reset discarded a live recording (see
  /// `reset()`).
  @discardableResult
  public mutating func rebind(keys: Set<Int>, activation: TriggerActivation) -> Bool {
    self.keys = keys
    let modeChanged = activation != gate.activation
    // An unbound active key resets even with the gate idle (a combo cancelled
    // its press, the key still down): its up-event can no longer match, so it
    // would hold `activeKeyCode` and lock every other key out. With no active
    // key the gate is idle and nothing is held, so a reset would change nothing.
    let activeUnbound = activeKeyCode.map { !keys.contains($0) } ?? false  // mutate-ok: no key, idle gate
    let discardedRecording = activeUnbound || (modeChanged && !gate.isIdle) ? reset() : false
    // The gate's mode is `let` (its determinism contract), so a new mode is a
    // fresh gate — built here, once per change, never per press. The gate is
    // idle by now, and an idle gate holds nothing to lose.
    if modeChanged {
      gate = DictationKeyGate(holdThreshold: gate.holdThreshold, activation: activation)
    }
    return discardedRecording
  }

  /// Recovery after the host's event tap was disabled (by timeout, or by user input
  /// while it was down) and re-enabled: events may have been dropped, so the gate's
  /// state may no longer match the keyboard.
  ///
  /// `heldFlags` is the caller's read of the modifier flags physically down *right
  /// now* — `CGEventSource.flagsState` on the app side, the one CoreGraphics-typed
  /// input, which is why it's passed in rather than read here. The router checks
  /// the *active* trigger's device bit in it, as `Event.fromFlags` does, so which
  /// key decides is settled here rather than in the shell. If it is held, nothing
  /// that matters was lost: the key-up is still coming and
  /// the gate is coherent, so the state is kept — resetting would discard speech the
  /// user is mid-sentence on. If it isn't, the trigger's key-up may have been among
  /// the dropped events, so the gate is reset.
  ///
  /// Returns whether that reset discarded a live recording the caller must cancel
  /// upstream, matching `reset()` and `rebind(keys:activation:)`. This lived in the
  /// shell as a bare `if`, where nothing could test it — the app target has no test
  /// target and a `CGEventTap` can't be driven from XCUITest — while carrying the
  /// worst failure of the three decisions here: a session left in `.recording` with
  /// no key event able to end it, until the auto-release cap pastes an unprompted
  /// transcript.
  @discardableResult
  public mutating func recoverFromDroppedEvents(heldFlags: UInt64) -> Bool {
    // Clear any stale held-through key whose release may have been dropped while
    // the tap was disabled.
    if let held = heldThroughReset.flatMap(TriggerKey.init(rawValue:)), heldFlags & held.deviceModifierMask == 0 {
      heldThroughReset = nil
    }
    // Only a physically held trigger (`modifierIsDown == true`) can have lost its
    // key-up while the tap was disabled. A latched (tap-to-toggle) recording has
    // no key held by design, so a missing modifier bit must not discard it.
    guard modifierIsDown else {
      return false
    }
    let activeKey = activeKeyCode.flatMap(TriggerKey.init(rawValue:))
    guard activeKey.map({ heldFlags & $0.deviceModifierMask == 0 }) ?? true else {
      return false
    }
    let discardedRecording = reset()
    // `reset()` moves `activeKeyCode` into `heldThroughReset` while
    // `modifierIsDown` was true; drop it immediately when the key is already up.
    if let held = heldThroughReset.flatMap(TriggerKey.init(rawValue:)), heldFlags & held.deviceModifierMask == 0 {
      heldThroughReset = nil
    }
    return discardedRecording
  }

  /// Clears the gate (and the modifier-down tracker) because the events it was
  /// tracking can no longer be trusted — the binding changed, or the host's
  /// event tap was disabled and events were dropped — or are over: a discard,
  /// a dictation that ended without a key event. A trigger still down is kept
  /// as `heldThroughReset`, inert until it is let go. Returns true when the
  /// reset discarded a live gate state (armed or latched): no future key event
  /// can end that dictation, so the caller must cancel the recording upstream
  /// — otherwise the session sits in `.recording` until the auto-release cap
  /// pastes an unprompted transcript.
  @discardableResult
  public mutating func reset() -> Bool {
    let discardedRecording = !gate.isIdle
    gate.reset()
    if modifierIsDown { heldThroughReset = activeKeyCode }
    modifierIsDown = false
    activeKeyCode = nil
    return discardedRecording
  }
}
