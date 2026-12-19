import Testing

@testable import BlurtiOS
@testable import BlurtiOSCore

extension ListeningWindowTests {
  @Test("Leaving the app during activation never starts the microphone in the background")
  func backgroundDuringActivation() async {
    let rig = WindowRig(store: store)
    let hold = Hold()
    rig.audio.activationHold = hold
    rig.window.open()
    #expect(await until { hold.isHolding })
    #expect(rig.state?.window == .opening && !store.isListening)
    rig.app.state = .background
    hold.release()
    #expect(await until { rig.state?.reason == .needsForeground && rig.audio.deactivated == 1 })
    #expect(rig.source.opened == 0 && rig.state?.window == .closed)
  }

  @Test("A blocked microphone publishes opening, renews its lease and times out without a ready record")
  func openingTimeout() async {
    let rig = WindowRig(store: store, holdsOpen: true)
    var ready = false
    rig.window.onRecord = { if $0.micLive { ready = true } }
    rig.window.open()
    #expect(await until { rig.source.openHold.isHolding })
    #expect(rig.state?.window == .opening && store.listeningState?.reason == .opening)
    #expect(rig.window.liveState.micLive == false && !store.isListening)
    let sequence = rig.state?.sequence
    rig.window.open()
    rig.window.beat()
    #expect(await until { rig.state?.sequence != sequence })
    #expect(rig.source.opened == 1 && rig.audio.activated == 1)
    let timeout = ListeningWindow.openTimeout
    #expect(await rig.step(timeout, once: timeout...timeout))
    #expect(await until { rig.state?.window == .closed })
    #expect(rig.window.lastError == ListeningSourceFailure.startTimedOut.errorDescription)
    #expect(store.listeningState?.reason == .micBusy)
    #expect(!ready && !store.isListening)
    rig.source.openHold.release()
    #expect(await until { rig.audio.deactivated == 1 })
    #expect(!ready && !rig.source.isOpen && rig.source.closed == 1 && rig.idle.opened == 0)
    #expect(await rig.opened())
    #expect(rig.window.lastError == nil && rig.source.opened == 2 && store.isListening)
  }

  @Test("Stop wins during a non-cancellable open and rapid toggles never overlap microphone owners")
  func stopWhileOpening() async {
    let rig = WindowRig(store: store, holdsOpen: true)
    rig.window.open()
    #expect(await until { rig.source.openHold.isHolding })
    #expect(await rig.closed())
    #expect(rig.window.lastError == nil && !rig.window.isOn && !store.isListening)
    for _ in 0..<4 {
      rig.window.open()
      #expect(await until { rig.state?.window == .opening })
      #expect(await rig.closed())
    }
    rig.window.open()
    #expect(await until { rig.state?.window == .opening })
    #expect(rig.source.opened == 1 && rig.audio.activated == 1 && rig.idle.opened == 0)
    rig.source.openHold.release()
    #expect(await until { rig.state?.window == .open })
    #expect(rig.source.closed == 1 && rig.audio.deactivated == 1 && rig.source.opened == 2)
    #expect(rig.idle.opened == 1 && rig.idle.generation == 6 && store.isListening)
  }

  @Test("A retry waiting for the old source to close also has a deadline")
  func retryDuringCleanup() async {
    let rig = WindowRig(store: store, holdsOpen: true, holdsClose: true)
    rig.window.open()
    #expect(await until { rig.source.openHold.isHolding })
    #expect(await rig.closed())
    rig.source.openHold.release()
    #expect(await until { rig.source.isClosing })
    rig.window.open()
    #expect(await until { rig.state?.window == .opening })
    let timeout = ListeningWindow.openTimeout
    #expect(await rig.step(timeout, once: timeout...timeout))
    #expect(await until { rig.state?.reason == .micBusy })
    rig.source.releaseClose()
    #expect(await until { !rig.window.draining })
    #expect(rig.source.opened == 1 && rig.audio.deactivated == 1 && rig.idle.opened == 0)
    #expect(rig.state?.window == .closed && !store.isListening)
  }
}
