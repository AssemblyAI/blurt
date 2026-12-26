import Testing

@testable import BlurtEngine

/// The router's three jobs on top of `DictationKeyGate` (whose tap/hold semantics
/// have their own suites): only the bound keycode's flag *edges* reach the gate
/// — `flagsChanged` deliveries re-report the bit whether or not it changed, so
/// a repeat must not double-fire — reset/rebind report whether they
/// discarded a live recording the host has to cancel upstream, and dropped-event
/// recovery decides whether a disabled-then-re-enabled tap keeps the gate's state.
@Suite("DictationKeyRouter")
struct DictationKeyRouterTests {
  private let trigger = TriggerKey.rightCommand.keyCode
  private let otherModifier = TriggerKey.rightOption.keyCode

  private func downEvent(_ keyCode: Int) -> DictationKeyRouter.Event {
    .flagsChanged(keyCode: keyCode, triggerFlagIsOn: true)
  }

  private func upEvent(_ keyCode: Int) -> DictationKeyRouter.Event {
    .flagsChanged(keyCode: keyCode, triggerFlagIsOn: false)
  }

  @Test("a click while the trigger is down is a modifier-click: it cancels the press")
  func clickCancelsPress() {
    var router = DictationKeyRouter(keys: [55])
    #expect(router.handle(.flagsChanged(keyCode: 55, triggerFlagIsOn: true), at: .zero) == .start)
    #expect(router.handle(.pointerDown, at: .milliseconds(80)) == .cancel)
    #expect(router.handle(.flagsChanged(keyCode: 55, triggerFlagIsOn: false), at: .milliseconds(150)) == .ignore)
    // With nothing pressed, a click is nothing.
    #expect(router.handle(.pointerDown, at: .seconds(1)) == .ignore)
  }

  @Test("a held press is start → stop")
  func holdIsStartStop() {
    var router = DictationKeyRouter(keys: [trigger])
    #expect(router.handle(downEvent(trigger), at: .zero) == .start)
    #expect(router.handle(upEvent(trigger), at: .seconds(2)) == .stop)
  }

  @Test("a repeated down-state delivery doesn't re-fire the gate")
  func repeatedDownStateIsDeduped() {
    // While the trigger is held, another flags delivery can re-report its bit
    // still set; re-arming the gate on it would corrupt the tap/hold timing.
    var router = DictationKeyRouter(keys: [trigger])
    #expect(router.handle(downEvent(trigger), at: .zero) == .start)
    #expect(router.handle(downEvent(trigger), at: .milliseconds(50)) == .ignore)
    // The eventual release still stops the (single) dictation.
    #expect(router.handle(upEvent(trigger), at: .seconds(2)) == .stop)
  }

  @Test("an up-state delivery with no tracked down is ignored")
  func upWithoutDownIsIgnored() {
    var router = DictationKeyRouter(keys: [trigger])
    #expect(router.handle(upEvent(trigger), at: .zero) == .ignore)
  }

  @Test("flag changes reported for another keycode never reach the gate")
  func otherKeycodeFlagsAreIgnored() {
    // E.g. right ⌥ going down while right ⌘ is bound: the delivery's flags may
    // even carry the trigger's bit, but the event isn't about the bound key.
    var router = DictationKeyRouter(keys: [trigger])
    #expect(router.handle(downEvent(otherModifier), at: .zero) == .ignore)
    #expect(router.handle(upEvent(otherModifier), at: .seconds(2)) == .ignore)
  }

  @Test("another key over a fresh press is a combo and cancels")
  func comboCancelsFreshCapture() {
    var router = DictationKeyRouter(keys: [trigger])
    #expect(router.handle(downEvent(trigger), at: .zero) == .start)
    #expect(router.handle(.keyDown(keyCode: 8), at: .milliseconds(100)) == .cancel)  // ⌘C
  }

  @Test("the trigger's own keyDown is not a combo")
  func triggerKeyDownIsNotACombo() {
    var router = DictationKeyRouter(keys: [trigger])
    #expect(router.handle(downEvent(trigger), at: .zero) == .start)
    #expect(router.handle(.keyDown(keyCode: trigger), at: .milliseconds(100)) == .ignore)
    #expect(router.handle(upEvent(trigger), at: .seconds(2)) == .stop)
  }

  @Test("a short tap latches; the next tap stops")
  func tapToToggle() {
    var router = DictationKeyRouter(keys: [trigger])
    #expect(router.handle(downEvent(trigger), at: .zero) == .start)
    #expect(router.handle(upEvent(trigger), at: .milliseconds(200)) == .latch)  // latched
    #expect(router.handle(downEvent(trigger), at: .seconds(5)) == .ignore)
    #expect(router.handle(upEvent(trigger), at: .seconds(5) + .milliseconds(200)) == .stop)
  }

  @Test("with several triggers bound, each one starts a dictation and reports itself")
  func anyBoundTriggerStarts() {
    var router = DictationKeyRouter(keys: [trigger, otherModifier])
    #expect(router.handle(downEvent(otherModifier), at: .zero) == .start)
    #expect(router.activeKeyCode == otherModifier)
    #expect(router.handle(upEvent(otherModifier), at: .seconds(2)) == .stop)
    #expect(router.activeKeyCode == nil)
    #expect(router.handle(downEvent(trigger), at: .seconds(3)) == .start)
    #expect(router.activeKeyCode == trigger)
  }

  @Test("the trigger that started a dictation owns it until the gate is idle")
  func otherTriggersAreIgnoredWhileOneOwnsTheGate() {
    var router = DictationKeyRouter(keys: [trigger, otherModifier])
    #expect(router.handle(downEvent(trigger), at: .zero) == .start)
    #expect(router.handle(upEvent(trigger), at: .milliseconds(200)) == .latch)
    // Another trigger tapped over the latched recording neither stops nor
    // re-starts it, and isn't a combo.
    #expect(router.handle(downEvent(otherModifier), at: .seconds(1)) == .ignore)
    #expect(router.handle(upEvent(otherModifier), at: .seconds(1) + .milliseconds(200)) == .ignore)
    #expect(router.handle(.keyDown(keyCode: otherModifier), at: .seconds(1)) == .ignore)
    #expect(router.activeKeyCode == trigger)
    // The owner's next tap stops it and frees the gate for either key.
    #expect(router.handle(downEvent(trigger), at: .seconds(2)) == .ignore)
    #expect(router.handle(upEvent(trigger), at: .seconds(2) + .milliseconds(200)) == .stop)
    #expect(router.handle(downEvent(otherModifier), at: .seconds(3)) == .start)
  }

  @Test("a combo-cancelled press keeps ownership until its key is released")
  func cancelledPressKeepsOwnershipUntilKeyUp() {
    var router = DictationKeyRouter(keys: [trigger, otherModifier])
    #expect(router.handle(downEvent(trigger), at: .zero) == .start)
    #expect(router.handle(.keyDown(keyCode: 8), at: .milliseconds(100)) == .cancel)
    #expect(router.handle(downEvent(otherModifier), at: .milliseconds(200)) == .ignore)
    #expect(router.handle(upEvent(trigger), at: .milliseconds(300)) == .ignore)
    #expect(router.activeKeyCode == nil)
  }

  // Note: `reset()`/`rebind(_:)` results are hoisted into locals below because
  // #expect can't invoke a mutating method directly (its expansion captures the
  // receiver in an immutable closure).

  @Test("reset while idle reports nothing discarded")
  func resetWhileIdle() {
    var router = DictationKeyRouter(keys: [trigger])
    let discarded = router.reset()
    #expect(!discarded)
  }

  @Test("reset mid-recording reports the discarded recording")
  func resetMidRecordingReportsDiscard() {
    var router = DictationKeyRouter(keys: [trigger])
    #expect(router.handle(downEvent(trigger), at: .zero) == .start)
    let discarded = router.reset()
    #expect(discarded)
    // The tracker cleared too: the stale key-up is ignored, a new press starts.
    #expect(router.handle(upEvent(trigger), at: .seconds(2)) == .ignore)
    #expect(router.handle(downEvent(trigger), at: .seconds(3)) == .start)
  }

  @Test("reset over a latched recording reports the discarded recording")
  func resetOverLatchedReportsDiscard() {
    var router = DictationKeyRouter(keys: [trigger])
    #expect(router.handle(downEvent(trigger), at: .zero) == .start)
    #expect(router.handle(upEvent(trigger), at: .milliseconds(200)) == .latch)  // latched
    let discarded = router.reset()
    #expect(discarded)
  }

  @Test("a latch left behind by a keyless dictation end doesn't swallow the next press")
  func resetClearsLatchSoNextPressStarts() {
    // The bug this pins: when a dictation ends WITHOUT a key event — the
    // auto-release cap fires, or the press is refused/failed — the gate stays
    // `.latched`. A latched `modifierDown` returns `.ignore` and the `modifierUp`
    // after it returns `.stop`, which no-ops on an already-terminal session, so
    // the user's whole next press does nothing. `DictationKeyTap`'s
    // `syncAfterTerminalPhase()` calls `reset()` to clear it; this pins that a
    // reset genuinely restores the next press.
    var router = DictationKeyRouter(keys: [trigger])
    #expect(router.handle(downEvent(trigger), at: .zero) == .start)
    #expect(router.handle(upEvent(trigger), at: .milliseconds(200)) == .latch)  // latched

    // Without the reset, this next tap is swallowed — the exact dead press.
    var swallowed = router
    #expect(swallowed.handle(downEvent(trigger), at: .seconds(5)) == .ignore)

    router.reset()
    #expect(router.handle(downEvent(trigger), at: .seconds(5)) == .start)
  }

  @Test("reset after a keyless end ignores a stale key-up, then starts cleanly")
  func resetWhileHeldThenReleaseIsInert() {
    // The auto-release/failed-press case where the trigger is still physically
    // held when the phase goes terminal. `syncAfterTerminalPhase` resets anyway
    // (the dictation is over), which clears the modifier tracker — so the release
    // that follows must route to `.ignore` rather than emitting a spurious `.stop`,
    // and the press after that must start normally.
    var router = DictationKeyRouter(keys: [trigger])
    #expect(router.handle(downEvent(trigger), at: .zero) == .start)

    router.reset()  // terminal phase arrived while the key is still down

    #expect(router.handle(upEvent(trigger), at: .milliseconds(300)) == .ignore)
    #expect(router.handle(downEvent(trigger), at: .seconds(2)) == .start)
  }

  @Test("rebind mid-recording discards it and switches keycodes")
  func rebindMidRecording() {
    var router = DictationKeyRouter(keys: [trigger])
    #expect(router.handle(downEvent(trigger), at: .zero) == .start)
    // Rebinding means the old key's up-event can never match — the caller must
    // cancel the capture rather than let the auto-release cap paste it.
    let discarded = router.rebind(keys: [otherModifier], activation: .tapOrHold)
    #expect(discarded)
    #expect(router.keys == [otherModifier])
    // The old key is now irrelevant; the new one drives dictation.
    #expect(router.handle(downEvent(trigger), at: .seconds(1)) == .ignore)
    #expect(router.handle(downEvent(otherModifier), at: .seconds(2)) == .start)
  }

  @Test("turning another key on or off mid-recording keeps the recording")
  func rebindOtherKeyKeepsRecording() {
    var router = DictationKeyRouter(keys: [trigger])
    #expect(router.handle(downEvent(trigger), at: .zero) == .start)
    #expect(router.handle(upEvent(trigger), at: .milliseconds(200)) == .latch)
    let added = router.rebind(keys: [trigger, otherModifier], activation: .tapOrHold)
    #expect(!added)
    let removed = router.rebind(keys: [trigger], activation: .tapOrHold)
    #expect(!removed)
    // Still latched: the next tap of the active key stops it.
    #expect(router.handle(downEvent(trigger), at: .seconds(2)) == .ignore)
    #expect(router.handle(upEvent(trigger), at: .milliseconds(2_100)) == .stop)
  }

  @Test("changing the mode mid-recording discards it even with the same keys")
  func rebindModeMidRecording() {
    var router = DictationKeyRouter(keys: [trigger])
    #expect(router.handle(downEvent(trigger), at: .zero) == .start)
    let discarded = router.rebind(keys: [trigger], activation: .hold)
    #expect(discarded)
  }

  @Test("rebind while idle reports nothing discarded")
  func rebindWhileIdle() {
    var router = DictationKeyRouter(keys: [trigger])
    let discarded = router.rebind(keys: [otherModifier], activation: .tapOrHold)
    #expect(!discarded)
  }

  @Test("rebind swaps the activation mode the gate applies")
  func rebindSwapsActivationMode() {
    var router = DictationKeyRouter(keys: [trigger])
    router.rebind(keys: [trigger], activation: .hold)
    // Under hold-only a quick release stops instead of latching — the tap-or-hold
    // gate this router was built with would have returned `.ignore` here.
    #expect(router.handle(downEvent(trigger), at: .zero) == .start)
    #expect(router.handle(upEvent(trigger), at: .milliseconds(200)) == .stop)
  }

  @Test("dropped-event recovery keeps a recording whose trigger is still held")
  func recoveryWhileStillHeldKeepsTheRecording() {
    // The tap was disabled mid-sentence. The key-up hasn't happened yet, so it is
    // still coming and the gate is coherent — resetting here would throw away
    // speech the user is in the middle of.
    var router = DictationKeyRouter(keys: [trigger])
    #expect(router.handle(downEvent(trigger), at: .zero) == .start)

    // Bound to a local rather than asserted inline: `#expect` rewrites a bare
    // function call into a closure taking an *immutable* receiver, so a `mutating`
    // method can't be called inside it — same reason the rebind cases above bind
    // `discarded` first.
    let discarded = router.recoverFromDroppedEvents(heldFlags: TriggerKey.rightCommand.deviceModifierMask)
    #expect(!discarded)

    // The gate kept its state, so the eventual release still stops this dictation
    // rather than routing to `.ignore` as it would after a reset.
    #expect(router.handle(upEvent(trigger), at: .seconds(2)) == .stop)
  }

  @Test("dropped-event recovery discards a recording whose key-up was lost")
  func recoveryAfterReleaseDiscardsTheRecording() {
    // The trigger is no longer held, so its key-up was among the dropped events and
    // will never arrive. Left latched, the session would sit in `.recording` until
    // the auto-release cap pasted an unprompted transcript — so the reset must
    // report the discarded recording for the host to cancel upstream.
    var router = DictationKeyRouter(keys: [trigger])
    #expect(router.handle(downEvent(trigger), at: .zero) == .start)

    let discarded = router.recoverFromDroppedEvents(heldFlags: 0)
    #expect(discarded)

    // The tracker was cleared with the gate, so a stale up can't emit a spurious
    // `.stop`, and the next press starts cleanly.
    #expect(router.handle(upEvent(trigger), at: .milliseconds(300)) == .ignore)
    #expect(router.handle(downEvent(trigger), at: .seconds(2)) == .start)
  }

  @Test("dropped-event recovery over an idle gate discards nothing, either way")
  func recoveryWhileIdleDiscardsNothing() {
    // The common case: the tap times out with no dictation in flight. Neither
    // branch may claim a recording was discarded, or the host cancels a session
    // that was never recording.
    var router = DictationKeyRouter(keys: [trigger])
    let discardedAfterRelease = router.recoverFromDroppedEvents(heldFlags: 0)
    #expect(!discardedAfterRelease)
    let discardedWhileHeld = router.recoverFromDroppedEvents(heldFlags: TriggerKey.rightCommand.deviceModifierMask)
    #expect(!discardedWhileHeld)
    // Still usable afterwards.
    #expect(router.handle(downEvent(trigger), at: .seconds(1)) == .start)
  }

  @Test("dropped-event recovery preserves a latched (tap-to-toggle) recording")
  func recoveryPreservesALatchedRecording() {
    // A tapped recording has no key physically held by design, so a brief tap
    // timeout (`heldFlags == 0`) must not throw away the active recording.
    var router = DictationKeyRouter(keys: [trigger])
    #expect(router.handle(downEvent(trigger), at: .zero) == .start)
    #expect(router.handle(upEvent(trigger), at: .milliseconds(100)) == .latch)  // latched

    let discarded = router.recoverFromDroppedEvents(heldFlags: 0)
    #expect(!discarded)
    // The next tap still stops the latched recording cleanly.
    #expect(router.handle(downEvent(trigger), at: .seconds(1)) == .ignore)
    #expect(router.handle(upEvent(trigger), at: .milliseconds(1_100)) == .stop)
  }

  @Test("dropped-event recovery discards a second tap over a latched recording whose key-up was lost")
  func recoveryDiscardsLostKeyUpOverLatched() {
    var router = DictationKeyRouter(keys: [trigger])
    #expect(router.handle(downEvent(trigger), at: .zero) == .start)
    #expect(router.handle(upEvent(trigger), at: .milliseconds(100)) == .latch)
    #expect(router.handle(downEvent(trigger), at: .seconds(1)) == .ignore)

    let discarded = router.recoverFromDroppedEvents(heldFlags: 0)
    #expect(discarded)
  }

  @Test("dropped-event recovery checks the active trigger's bit, not another trigger's")
  func recoveryReadsTheActiveKeysBit() {
    // Right ⌥ owns the gate while right ⌘ — also bound — is held: right ⌥'s key-up
    // may have been dropped, so another trigger's bit must not keep the recording.
    var router = DictationKeyRouter(keys: [trigger, otherModifier])
    #expect(router.handle(downEvent(otherModifier), at: .zero) == .start)

    let discarded = router.recoverFromDroppedEvents(heldFlags: TriggerKey.rightCommand.deviceModifierMask)
    #expect(discarded)
  }

  @Test("a flagsChanged for a key that is no trigger never reads as down, whatever the flags")
  func nonTriggerFlagsReadUp() {
    let keyA = 0
    #expect(TriggerKey(rawValue: keyA) == nil)
    #expect(
      DictationKeyRouter.Event.fromFlags(keyCode: keyA, rawFlags: .max)
        == .flagsChanged(keyCode: keyA, triggerFlagIsOn: false))
  }

  @Test("recovery can't read a held bit for a bound keycode that is no trigger key, so it resets")
  func recoveryResetsUnreadableKey() {
    let keyA = 0
    var router = DictationKeyRouter(keys: [keyA])
    #expect(router.handle(downEvent(keyA), at: .zero) == .start)
    // Every bit set, yet none of them is this key's: the key-up may still have been dropped.
    let discarded = router.recoverFromDroppedEvents(heldFlags: .max)
    #expect(discarded)
    #expect(router.activeKeyCode == nil)
  }
}

extension DictationKeyRouterTests {
  @Test("dropped-event recovery after a lost key-up lets the next press start without a key-up")
  func recoveryAfterLostKeyUpAllowsImmediateNextPress() {
    var router = DictationKeyRouter(keys: [trigger])
    #expect(router.handle(downEvent(trigger), at: .zero) == .start)

    let discarded = router.recoverFromDroppedEvents(heldFlags: 0)
    #expect(discarded)
    #expect(router.handle(downEvent(trigger), at: .seconds(1)) == .start)
  }
}
