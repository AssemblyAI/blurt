import Testing
import UIKit

@testable import BlurtiOS
@testable import BlurtiOSCore

// Like ListeningWindowTests, keep one window opening at a time in this suite.
@Suite("Listening window: PiP idle reset", .serialized)
struct ListeningWindowPipResetTests {
  @Test("reopening after PiP waits for the new generation to park before HopReturn is ready")
  func reopenWaitsForNewGenerationPip() async throws {
    let rig = await openedInPipMode()

    rig.window.close()
    #expect(await until { rig.state?.window == .closed })
    #expect(rig.state?.idle == .held)

    rig.window.open()
    #expect(await until { rig.state?.window == .open })
    #expect(rig.idle.generation == 2)

    let gen2Open = try #require(rig.state)
    #expect(gen2Open.idle == .held)
    #expect(!HopReturn.isReady(gen2Open, keeperExpected: true))

    rig.idle.report?(.idleChanged(.pip), 2)
    #expect(await until { rig.state.map { HopReturn.isReady($0, keeperExpected: true) } == true })
  }

  @Test("foreground resume after background keeper loss resets stale PiP idle to held before re-arming")
  func foregroundResumeClearsStalePipBeforeRearming() async throws {
    let rig = await openedInPipMode()

    rig.app.state = .background
    rig.idle.parked = true
    rig.idle.keeperActive = false
    rig.idle.report?(.sourceDied(.needsForeground), 1)
    #expect(await until { rig.state?.window == .interrupted && rig.state?.reason == .needsForeground })

    var openIdleHistory: [ListeningState.Idle] = []
    rig.window.onRecord = { record in
      if record.window == .open {
        openIdleHistory.append(record.idle)
      }
    }

    rig.app.state = .active
    rig.window.foregrounded(turnedOff: false)
    #expect(await until { rig.state?.window == .open })

    #expect(openIdleHistory == [.held])
    let resumedState = try #require(rig.state)
    #expect(!HopReturn.isReady(resumedState, keeperExpected: true))
  }

  @Test("background resume keeps PiP when the keeper stayed alive through interruption")
  func backgroundResumeWithLiveKeeperKeepsPip() async throws {
    let rig = await openedInPipMode()

    rig.app.state = .background
    rig.idle.parked = true
    rig.idle.keeperActive = true
    rig.audio.sink.yield(.interruptionBegan)
    #expect(await until { rig.state?.window == .interrupted })

    rig.audio.sink.yield(.interruptionEnded(shouldResume: true))
    #expect(await until { rig.state?.window == .open })

    let resumedState = try #require(rig.state)
    #expect(resumedState.idle == .pip)
    #expect(HopReturn.isReady(resumedState, keeperExpected: true))
  }

  private func openedInPipMode() async -> WindowRig {
    let rig = WindowRig(store: SharedStore.scratch(#fileID))
    rig.window.start()
    #expect(await rig.opened())
    rig.idle.report?(.idleChanged(.pip), 1)
    #expect(await until { rig.state?.idle == .pip })
    return rig
  }
}
