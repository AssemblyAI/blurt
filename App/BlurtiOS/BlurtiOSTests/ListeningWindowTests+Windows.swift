import Testing

@testable import BlurtiOS
@testable import BlurtiOSCore

// MARK: - One window after another
//
// What the window keeps apart across a close and a reopen: the idle mode's
// reports, which name the window they were made for; the audio session's
// interruption, which a Stop during a call must not carry over; and the hop
// over an interrupted window, which waits for the idle mode to let go before
// the next source opens.

extension ListeningWindowTests {
  @Test("A failed session start explains why the switch turned off until a successful retry")
  func activationErrorClearsOnRetry() async {
    let rig = WindowRig(store: store)
    rig.audio.failActivation = true
    rig.window.open()
    #expect(await until { rig.state?.window == .closed && rig.state?.reason == .micBusy })
    #expect(rig.window.lastError != nil)
    #expect(rig.source.opened == 0)
    rig.audio.failActivation = false
    #expect(await rig.opened())
    #expect(rig.window.lastError == nil)
  }

  #if targetEnvironment(simulator)
    @Test("Publishing the opening record preserves the microphone's failure message")
    func refusedMicrophone() async {
      let window = ListeningWindow(
        store: store,
        source: SimulatorAudioSource(fault: .refuseStart, usesMicrophone: false),
        audioSession: FakeAudioSession(),
        appState: { .active },
        backgroundTasks: FakeBackgroundTasks(),
        clock: TestClock(),
        now: { .distantPast },
        idle: FakeIdle()
      )
      window.open()
      #expect(await until { window.state?.window == .closed && window.state?.reason == .micBusy })
      let failure = ListeningSourceFailure.configureFailed(code: SimulatorAudioSource.Fault.errorCode)
      #expect(window.lastError == failure.errorDescription)
    }
  #endif

  @Test("an idle report for the window before changes nothing; one for the window that is up lands")
  func staleIdleReport() async {
    let rig = WindowRig(store: store)
    await rig.opened()
    await rig.closed()
    await rig.opened()
    #expect(rig.idle.generation == 2)
    #expect(rig.state?.window == .open && rig.state?.idle == .held && rig.state?.micLive == true)
    let sequence = rig.state?.sequence ?? 0
    rig.idle.report?(.sourceDied(.needsForeground), 1)
    rig.idle.report?(.idleChanged(.pip), 1)
    rig.idle.report?(.idleChanged(.pip), 2)
    // Reports reach the window's loop in order: once the current one has
    // landed, a stale one let through would have too, and left its record.
    #expect(await until { rig.state?.idle == .pip })
    #expect(rig.state?.sequence == sequence + 1, "the stale reports changed nothing")
    #expect(rig.state?.window == .open && rig.state?.micLive == true)
  }

  @Test("a Stop during a call leaves no interruption on the next window's books: the source's own is news again")
  func interruptionResetByTheNextWindow() async {
    let rig = WindowRig(store: store)
    await rig.opened()
    await rig.interrupted()
    await rig.closed()
    #expect(rig.audio.deactivated == 0, "the session stays active through the call")
    await rig.opened()
    rig.source.eventSink.yield(.interrupted(reason: "audioDeviceInUseByAnotherClient"))
    #expect(await until { rig.state?.window == .interrupted })
    #expect(rig.state?.reason == .interrupted)
  }

  @Test("a resume ends the interruption on the books even when the session's own end never came")
  func interruptionResetByResume() async {
    let rig = WindowRig(store: store)
    await rig.opened()
    await rig.interrupted()
    rig.window.foregrounded(turnedOff: false)
    #expect(await until { rig.state?.window == .open })
    #expect(rig.source.held == 1)
    rig.source.eventSink.yield(.interrupted(reason: "audioDeviceInUseByAnotherClient"))
    #expect(await until { rig.state?.window == .interrupted })
  }

  @Test("a hop over an interrupted window waits for the idle mode to let go before the next source opens")
  func hopWaitsForTheIdleMode() async {
    let rig = WindowRig(store: store, holdsClosing: true)
    await rig.opened()
    await rig.interrupted()
    rig.window.open()
    #expect(await until { rig.idle.isClosing }, "the hop never asked the idle mode to let go")
    #expect(rig.ledger.lines == ["source.open", "idle.closing"], "the source waits for the idle mode")
    rig.idle.releaseClosing()
    #expect(await until { rig.source.opened == 2 && rig.state?.window == .open })
    #expect(rig.ledger.lines == ["source.open", "idle.closing", "idle.closed", "source.close", "source.open"])
    #expect(rig.idle.closed == 1 && rig.idle.opened == 2 && rig.idle.generation == 2)
    #expect(rig.tasks.ended == [ListeningWindow.interruptionTask])
  }
}
