import Foundation
import Testing

@testable import BlurtiOSCore

/// Second-tap and end-unseen behavior while an owned dictation is `.connecting`
/// and the phase snapshot on screen still predates it.
extension PressHandshakeTests {
  @Test("second tap while .connecting over .idle or prior notice sends release for the owned dictation")
  func stopConnectingBeforeConnectingPhaseArrives() {
    func assertReleases(over initialPhase: PhaseSnapshot.State, inFlight prior: UUID?) {
      var handshake = PressHandshake()
      _ = handshake.handle(Fixture.micDown(phase: initialPhase, inFlight: prior), now: Fixture.at(0))
      let press = UUID()
      _ = handshake.handle(.pressSent(id: press, at: Fixture.at(0)), now: Fixture.at(0))
      _ = handshake.handle(Fixture.lift, now: Fixture.at(0.1))
      let owned = UUID()
      _ = handshake.handle(Fixture.ack(.started(owned), for: press), now: Fixture.at(0.2))
      #expect(handshake.state == .owned(dictation: owned, phase: .connecting))

      let secondTap = handshake.handle(Fixture.micDown(phase: initialPhase, inFlight: prior), now: Fixture.at(0.3))
      #expect(secondTap == [.armGate, .sendRelease(dictation: owned)])
    }
    assertReleases(over: .idle, inFlight: nil)
    assertReleases(over: .pasted, inFlight: UUID())
  }

  @Test("if the connecting dictation itself already ended unseen, a tap starts the next press")
  func connectingEndedUnseenStartsFreshPress() {
    var handshake = PressHandshake()
    let press = Fixture.pressed(&handshake)
    _ = handshake.handle(Fixture.lift, now: Fixture.at(0.1))
    let owned = UUID()
    _ = handshake.handle(Fixture.ack(.started(owned), for: press), now: Fixture.at(0.2))

    let nextTap = handshake.handle(Fixture.micDown(phase: .error, inFlight: owned), now: Fixture.at(0.3))
    #expect(nextTap == [.resetGate, .armGate, .sendPress, .showConnecting])
  }
}
