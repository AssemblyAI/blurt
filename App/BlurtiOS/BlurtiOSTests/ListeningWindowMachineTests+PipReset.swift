import Foundation
import Testing

@testable import BlurtiOSCore

extension ListeningWindowMachineTests {
  @Test("closing after PiP resets idle to held so the next window starts unparked")
  func closeAndReopenResetsPipIdle() throws {
    var machine = openWindow()
    _ = machine.handle(.idleChanged(1, .pip), now: t0 + 1)
    #expect(machine.idle == .pip)

    _ = machine.handle(.closeRequested, now: t0 + 2)
    let closedRecord = try record(machine.handle(.closed(1), now: t0 + 3))
    #expect(machine.state == .closed && machine.idle == .held)
    #expect(closedRecord.window == .closed && closedRecord.idle == .held)

    let idleBeat = try record(machine.heartbeat(micLive: false, now: t0 + 4))
    #expect(idleBeat.window == .closed && idleBeat.idle == .held)

    let openingRecord = try record(machine.handle(.openRequested(inForeground: true), now: t0 + 5))
    #expect(openingRecord.window == .opening && openingRecord.idle == .held)

    let reopened = try record(machine.handle(.opened(2), now: t0 + 6))
    #expect(machine.state == Machine.State.open(2, idle: .held, utterance: false))
    #expect(reopened.window == .open && reopened.idle == .held)

    let gen2Pip = try record(machine.handle(.idleChanged(2, .pip), now: t0 + 7))
    #expect(gen2Pip.idle == .pip)
  }

  @Test("reopening while closing or interrupted resets idle to held for the new generation")
  func reopenWhileClosingOrInterruptedResetsPipIdle() throws {
    var closing = openWindow()
    _ = closing.handle(.idleChanged(1, .pip), now: t0 + 1)
    _ = closing.handle(.closeRequested, now: t0 + 2)
    _ = closing.handle(.openRequested(inForeground: true), now: t0 + 3)
    let reopenStart = try record(closing.handle(.closed(1), now: t0 + 4))
    #expect(reopenStart.window == .opening && closing.idle == .held)
    let reopenOpen = try record(closing.handle(.opened(2), now: t0 + 5))
    #expect(reopenOpen.idle == .held)

    var paused = openWindow()
    _ = paused.handle(.idleChanged(1, .pip), now: t0 + 1)
    _ = paused.handle(.interruptionBegan(1, .interrupted), now: t0 + 2)
    let afterInterrupt = try record(paused.handle(.openRequested(inForeground: true), now: t0 + 3))
    #expect(afterInterrupt.window == .opening && paused.state == .opening(2) && paused.idle == .held)
    let afterOpen = try record(paused.handle(.opened(2), now: t0 + 4))
    #expect(afterOpen.idle == .held)
  }

  @Test("openFailed resets idle to held and background resumed preserves PiP")
  func openFailedResetsAndBackgroundResumePreservesPip() throws {
    var failed = openWindow(opened: false)
    _ = failed.handle(.idleChanged(1, .pip), now: t0 + 1)
    let failedRecord = try record(failed.handle(.openFailed(1, .micBusy), now: t0 + 2))
    #expect(failed.state == .closed && failed.idle == .held)
    #expect(failedRecord.window == .closed && failedRecord.idle == .held)

    var backgroundPaused = openWindow()
    _ = backgroundPaused.handle(.idleChanged(1, .pip), now: t0 + 1)
    _ = backgroundPaused.handle(.interruptionBegan(1, .interrupted), now: t0 + 2)
    let resumedRecord = try record(backgroundPaused.handle(.resumed(1), now: t0 + 3))
    #expect(backgroundPaused.state == Machine.State.open(1, idle: .pip, utterance: false))
    #expect(resumedRecord.idle == .pip)
  }
}
