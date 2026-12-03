import Testing

@testable import BlurtiOS
@testable import BlurtiOSCore

/// Window utterance lifecycle across `.connecting` before audio frames start,
/// and cleanup when a connecting dictation stops or is cancelled without
/// ever reaching `.recording`.
extension DictationCoordinatorTests {
  @MainActor
  private final class Endings {
    var calls: [Bool] = []
  }

  @Test("press opens window utterance during .connecting so closing stops the session")
  func utteranceOpenDuringConnecting() async {
    let (coordinator, rig) = coordinator(holdsStart: true)
    coordinator.start()
    let endings = Endings()
    let forward = rig.window.onEndingUtterance
    rig.window.onEndingUtterance = { keepWords in
      endings.calls.append(keepWords)
      await forward?(keepWords)
    }
    await rig.opened()

    let press = command(.press)
    send(press, to: coordinator)
    #expect(await until { coordinator.windowUtteranceOpen && rig.source.started == 1 })
    #expect(await until { rig.state?.utterance == true })
    #expect(coordinator.phase == .connecting)

    coordinator.stopListening()
    #expect(await until { endings.calls == [false] })
    rig.source.releaseStart()
    #expect(await until { !coordinator.windowUtteranceOpen && rig.state?.utterance == false })
  }

  @Test("cancelling during .connecting closes window utterance without reaching .recording")
  func cancelDuringConnectingClosesWindowUtterance() async {
    let (coordinator, rig) = coordinator(holdsStart: true)
    coordinator.start()
    await rig.opened()

    send(command(.press), to: coordinator)
    #expect(await until { coordinator.windowUtteranceOpen && rig.source.started == 1 })
    #expect(await until { rig.state?.utterance == true })

    send(command(.cancel), to: coordinator)
    rig.source.releaseStart()
    #expect(await until { coordinator.phase == .cancelled })
    #expect(await until { !coordinator.windowUtteranceOpen && rig.state?.utterance == false })
  }
}
