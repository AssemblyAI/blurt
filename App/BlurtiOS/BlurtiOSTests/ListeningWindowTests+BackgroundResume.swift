import Testing
import UIKit

@testable import BlurtiOS
@testable import BlurtiOSCore

// MARK: - Picture in Picture keeper loss and background resumes
//
// A parked `WindowedAudioSource` still reports `isOpen == true` once an
// audio-session interruption clears. If the PiP keeper died while in the
// background, resuming without `idle.isLive` or holding the source leaves the
// window publishing `micLive == true` over an unstartable background mic.

extension ListeningWindowTests {
  @Test("keeper stopping in the background leaves PictureInPictureIdle offline while still parked")
  func pipBackgroundStopKeepsIdleOffline() async {
    let appState = AppStateBox()
    let ledger = Ledger()
    let source = FakeListeningSource(ledger: ledger)
    let idle = PictureInPictureIdle(appState: { appState.state }, isSupported: { false })
    idle.report = { report, _ in
      switch report {
      case .idleChanged(let mode):
        ledger.note("idle.\(mode.rawValue)")

      case .sourceDied(let reason):
        ledger.note("died.\(reason.rawValue)")
      }
    }

    await source.open()
    do {
      try idle.windowOpened(source: source, generation: 1)
    } catch is PictureInPictureIdle.Unsupported {
      // Expected where Picture in Picture is stubbed out; source and generation are still armed.
    } catch {
      Issue.record("unexpected windowOpened error: \(error)")
    }

    idle.keeper.onStart?()
    #expect(await until { ledger.lines.contains("idle.pip") })

    appState.state = .background
    idle.keeper.onStop?()
    #expect(await until { ledger.lines.contains("died.needsForeground") })
    #expect(!idle.isLive, "source was never held in the background, so idle must stay offline")
    #expect(source.held == 0)

    appState.state = .active
    idle.keeper.onStop?()
    #expect(await until { ledger.lines.contains("idle.held") })
    #expect(idle.isLive)
    #expect(source.held == 1)

    await idle.windowClosing()
  }

  @Test("background resume does not reopen a parked source whose idle keeper is dead")
  func backgroundResumeRefusesParkedSourceWithoutKeeper() async {
    let rig = WindowRig(store: store)
    await rig.opened()
    rig.idle.parked = true
    rig.idle.keeperActive = false
    await rig.interrupted()

    rig.audio.sink.yield(.interruptionEnded(shouldResume: true))

    // The source is back at once, so the answer needs no poll step.
    #expect(await until { rig.state?.reason == .needsForeground && rig.tasks.ended.count == 1 })
    #expect(rig.state?.window == .interrupted)
    #expect(rig.state?.micLive == false)
    #expect(!store.isListening)
    #expect(rig.source.held == 0)

    // The foreground re-arms the idle mode, which starts unparked.
    let opened = rig.idle.opened
    rig.window.foregrounded(turnedOff: false)
    #expect(await until { rig.state?.window == .open && rig.state?.micLive == true })
    #expect(rig.source.held == 1)
    #expect(rig.idle.opened == opened + 1)
    #expect(!rig.idle.parked)
  }

  @Test("background resume over a parked source whose idle keeper is alive resumes")
  func backgroundResumeKeepsParkedSourceWithLiveKeeper() async {
    let rig = WindowRig(store: store)
    await rig.opened()
    rig.idle.parked = true
    rig.idle.keeperActive = true
    await rig.interrupted()

    rig.audio.sink.yield(.interruptionEnded(shouldResume: true))

    #expect(await until { rig.state?.window == .open && rig.state?.micLive == true })
    #expect(rig.source.held == 0, "a background resume never starts the source")
  }

  @Test("background resume refuses a parked source when activating the audio session fails")
  func backgroundResumeRefusesWhenActivationFails() async {
    let rig = WindowRig(store: store)
    await rig.opened()
    rig.idle.parked = true
    rig.idle.keeperActive = true
    await rig.interrupted()

    rig.audio.failActivation = true
    rig.audio.sink.yield(.interruptionEnded(shouldResume: true))

    #expect(await until { rig.state?.reason == .micBusy && rig.tasks.ended.count == 1 })
    #expect(rig.state?.window == .interrupted)
    #expect(rig.state?.micLive == false)
    #expect(!store.isListening)

    rig.audio.failActivation = false
    rig.window.open()
    #expect(await until { rig.state?.window == .open && rig.source.opened == 2 })
  }
}
