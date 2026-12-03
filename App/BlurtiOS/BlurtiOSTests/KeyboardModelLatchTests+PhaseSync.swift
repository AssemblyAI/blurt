import Foundation
import Testing

@testable import BlurtiOSCore

/// Reconciling `snapshot` against `Key.phase` on heartbeat and settling acks
/// when `Signal.phase` was dropped or a prior app launch vanished.
extension KeyboardModelLatchTests {
  @Test("heartbeat syncs a missed phase update so a finished foreign dictation does not wedge taps")
  func heartbeatSyncsMissedPhase() async {
    store.autoDictate = false
    let rig = KeyboardRig(store: store)
    let model = rig.model
    let clock = TestClock()
    model.clock = clock
    let start = Date()
    model.now = { start }
    let theirs = UUID()
    let started = PhaseSnapshot(
      state: .recording,
      message: nil,
      level: 0,
      at: start,
      dictation: DictationRef(id: theirs, ownerProcessID: "other"),
      launchID: KeyboardRig.launch
    )
    store.write(started, forKey: BlurtShared.Key.phase)
    model.phaseChanged()
    model.appeared()
    defer { model.disappeared() }
    #expect(await parked(on: clock, for: .seconds(SharedStore.keyboardHeartbeatInterval)))

    // The app finished the dictation and updated Key.phase, but Signal.phase was dropped.
    let ended = PhaseSnapshot(
      state: .idle, message: nil, level: 0, at: start.addingTimeInterval(1), launchID: KeyboardRig.launch
    )
    store.write(ended, forKey: BlurtShared.Key.phase)
    #expect(model.snapshot.state == .recording)

    clock.advance(by: .seconds(SharedStore.keyboardHeartbeatInterval))
    #expect(await until { model.snapshot.state == .idle })
    model.tapMic()
    #expect(rig.commands.sent.map(\.kind) == [.press])
  }

  @Test("settling ack reconciles missed Key.phase and clears a ghost snapshot from a dead launch")
  func settlingAckReconcilesMissedPhase() throws {
    let rig = KeyboardRig(store: store)
    let model = rig.model
    let start = Date()
    model.now = { start }
    let theirs = UUID()
    let ghost = PhaseSnapshot(
      state: .recording,
      message: nil,
      level: 0,
      at: start,
      dictation: DictationRef(id: theirs, ownerProcessID: "other"),
      launchID: UUID()
    )
    store.write(ghost, forKey: BlurtShared.Key.phase)
    model.phaseChanged()

    // Tap before Signal.phase arrives: sends release, then app (new launch) answers nothingInFlight.
    model.tapMic()
    #expect(rig.commands.sent.map(\.kind) == [.release])
    rig.answer(.nothingInFlight)
    #expect(model.snapshot.state == .idle && model.handshake.isIdle)
    model.tapMic()
    #expect(rig.commands.sent.map(\.kind) == [.release, .press])

    // Missed .pasted notice with .stopped ack also pulls the fresher Key.phase instead of staying stale.
    let press = try #require(rig.commands.sent.last)
    let mine = UUID()
    rig.answer(.started(mine), to: press)
    let rec = PhaseSnapshot(
      state: .recording,
      message: nil,
      level: 0,
      at: start.addingTimeInterval(2),
      answers: press.id,
      dictation: DictationRef(id: mine, ownerProcessID: KeyboardProcess.id),
      launchID: KeyboardRig.launch
    )
    store.write(rec, forKey: BlurtShared.Key.phase)
    model.phaseChanged()
    model.tapMic()
    let release = try #require(rig.commands.sent.last)
    #expect(release.kind == .release)
    let pasted = PhaseSnapshot(
      state: .pasted,
      message: "Pasted",
      level: 0,
      at: start.addingTimeInterval(3),
      answers: press.id,
      dictation: DictationRef(id: mine, ownerProcessID: KeyboardProcess.id),
      launchID: KeyboardRig.launch
    )
    store.write(pasted, forKey: BlurtShared.Key.phase)
    rig.answer(.stopped(mine), to: release)
    #expect(model.snapshot.state == .pasted && model.handshake.isIdle)
  }
}
