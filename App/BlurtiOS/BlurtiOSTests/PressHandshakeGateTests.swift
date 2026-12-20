import Foundation
import Testing

@testable import BlurtiOSCore

/// Taps while busy and changes to the app’s readiness record.
@Suite("Press handshake: the latch and the record")
struct PressHandshakeGateTests {
  typealias Fixture = HandshakeFixture

  let epoch = Fixture.epoch

  @Test("a tap starts recording and the next tap stops it")
  func tapThenFinish() {
    var handshake = PressHandshake()
    let down = handshake.handle(Fixture.micTapped(), now: epoch)
    #expect(down == [.sendPress, .showConnecting])
    let id = UUID()
    _ = handshake.handle(.pressSent(id: id, at: epoch), now: epoch)
    let dictation = UUID()
    _ = handshake.handle(Fixture.ack(.started(dictation), for: id), now: Fixture.at(0.1))
    #expect(handshake.state == .owned(dictation: dictation, phase: .connecting))
    _ = handshake.handle(Fixture.published(.recording, dictation: dictation), now: Fixture.at(0.5))
    let again = handshake.handle(Fixture.micTapped(phase: .recording, inFlight: dictation), now: Fixture.at(2))
    #expect(again == [.sendRelease(dictation: dictation)])
  }

  @Test("taps cannot start another press while unready or busy")
  func noNewPress() {
    var unready = PressHandshake()
    let refused = unready.handle(Fixture.micTapped(ready: false, reason: .opening), now: epoch)
    #expect(refused == [.hop(.opening)])
    var busy = PressHandshake()
    let words = busy.handle(Fixture.micTapped(phase: .processing, inFlight: UUID()), now: epoch)
    #expect(words == [.buzz])
    let unnamed = busy.handle(Fixture.micTapped(phase: .recording), now: epoch)
    #expect(unnamed == [.buzz])
    #expect(busy.isIdle)
    var pressing = PressHandshake()
    _ = Fixture.pressed(&pressing)
    let again = pressing.handle(Fixture.micTapped(), now: Fixture.at(0.1))
    #expect(again == [.nothing])
    var stopping = PressHandshake()
    let dictation = Fixture.owned(&stopping, phase: .recording)
    _ = stopping.handle(Fixture.micTapped(phase: .recording, inFlight: dictation), now: Fixture.at(5))
    _ = stopping.handle(.stopSent(id: UUID(), at: Fixture.at(5)), now: Fixture.at(5))
    let over = stopping.handle(Fixture.micTapped(phase: .recording, inFlight: dictation), now: Fixture.at(5.1))
    #expect(over == [.nothing])
    var processing = PressHandshake()
    let ours = Fixture.owned(&processing, phase: .processing)
    let made = processing.handle(Fixture.micTapped(phase: .processing, inFlight: ours), now: Fixture.at(3))
    #expect(made == [.buzz])
  }

  @Test("a foreign dictation latches and the tap stops it with its id")
  func foreign() {
    var handshake = PressHandshake()
    let dictation = UUID()
    let down = handshake.handle(Fixture.micTapped(phase: .recording, inFlight: dictation), now: epoch)
    #expect(down == [.sendRelease(dictation: dictation)])
    #expect(handshake.state == .foreign(dictation: dictation))
    let stop = UUID()
    _ = handshake.handle(.stopSent(id: stop, at: epoch), now: epoch)
    #expect(handshake.state == .stopping(id: stop, dictation: dictation, sentAt: epoch, resent: false))
    #expect(handshake.stopID == stop && handshake.dictationID == dictation)
    let stopped = handshake.handle(Fixture.ack(.stopped(dictation), for: stop), now: epoch)
    #expect(stopped == [.nothing])
    #expect(handshake.isIdle)
  }

  @Test("a foreign dictation's end frees the latch; another one running takes its place")
  func foreignEnds() {
    var handshake = PressHandshake()
    let first = UUID()
    _ = handshake.handle(Fixture.micTapped(phase: .connecting, inFlight: first), now: epoch)
    let second = UUID()
    let replaced = handshake.handle(Fixture.published(.recording, dictation: second), now: epoch)
    #expect(replaced == [.nothing])
    #expect(handshake.state == .foreign(dictation: second))
    let over = handshake.handle(Fixture.published(.pasted, dictation: second), now: epoch)
    #expect(over == [.nothing])
    #expect(handshake.isIdle)
  }

  @Test("a tap over an owned dictation that ended unseen starts a new recording")
  func ownedEndedUnseen() {
    var handshake = PressHandshake()
    let dictation = Fixture.owned(&handshake, phase: .recording)
    let lingering = handshake.handle(Fixture.micTapped(phase: .pasted, inFlight: UUID()), now: Fixture.at(4))
    #expect(lingering == [.nothing])
    #expect(handshake.isOwned)
    let fresh = handshake.handle(Fixture.micTapped(phase: .idle), now: Fixture.at(5))
    #expect(fresh == [.sendPress, .showConnecting])
    #expect(handshake.isIdle)
    var replaced = PressHandshake()
    _ = Fixture.owned(&replaced, phase: .recording)
    let theirs = UUID()
    let down = replaced.handle(Fixture.micTapped(phase: .recording, inFlight: theirs), now: Fixture.at(4))
    #expect(down == [.sendRelease(dictation: theirs)])
    #expect(replaced.state == .foreign(dictation: theirs))
    #expect(dictation != theirs)
  }

  @Test("tapping after a dictation ended unseen opens the app if its window closed")
  func endedUnseenNotReady() {
    var owned = PressHandshake()
    _ = Fixture.owned(&owned, phase: .recording)
    let closed = owned.handle(Fixture.micTapped(ready: false, reason: .sessionOff, phase: .idle), now: Fixture.at(5))
    #expect(closed == [.show(.sessionOff), .hop(.sessionOff)])
    #expect(owned.state == .unready(.sessionOff))
    var latched = PressHandshake()
    _ = Fixture.foreignViaLatch(&latched)
    let lapsed = latched.handle(
      Fixture.micTapped(ready: false, reason: .suspended, phase: .pasted), now: Fixture.at(20)
    )
    #expect(lapsed == [.show(.suspended), .hop(.suspended)])
    #expect(latched.unreadyReason == .suspended)
    var unsaid = PressHandshake()
    _ = Fixture.owned(&unsaid, phase: .recording)
    let silent = unsaid.handle(Fixture.micTapped(ready: false, phase: .error), now: Fixture.at(5))
    #expect(silent == [.show(.sessionOff), .hop(.sessionOff)])
  }

  @Test("a record merely not ready while owned keeps owned: the app is alive to end the dictation")
  func notReadyWhileOwned() {
    var handshake = PressHandshake()
    let dictation = Fixture.owned(&handshake, phase: .recording)
    let interrupted = handshake.handle(
      .stateChanged(Fixture.record(.interrupted, micLive: false)), now: Fixture.at(1)
    )
    #expect(interrupted == [.nothing])
    #expect(handshake.state == .owned(dictation: dictation, phase: .recording))
    let closed = handshake.handle(
      .stateChanged(Fixture.record(.closed, micLive: false, reason: .sessionOff)), now: Fixture.at(2)
    )
    #expect(closed == [.nothing])
    #expect(handshake.isOwned)
  }

  @Test("a lapsed lease, or no record, ends trust in the phase: owned, latched or pressing → suspended")
  func lapsedLeaseEndsTrust() {
    var owned = PressHandshake()
    _ = Fixture.owned(&owned, phase: .recording)
    let gone = owned.handle(.stateChanged(nil), now: Fixture.at(1))
    #expect(gone == [.show(.suspended)])
    #expect(owned.state == .unready(.suspended))
    var lapsed = PressHandshake()
    _ = Fixture.owned(&lapsed, phase: .recording)
    let stale = lapsed.handle(.stateChanged(Fixture.record(.open)), now: Fixture.at(ListeningState.lease))
    #expect(stale == [.show(.suspended)])
    #expect(lapsed.state == .unready(.suspended))
    var pressing = PressHandshake()
    _ = Fixture.pressed(&pressing)
    let dropped = pressing.handle(.stateChanged(nil), now: Fixture.at(0.1))
    #expect(dropped == [.show(.suspended)])
    var latched = PressHandshake()
    _ = Fixture.foreignViaLatch(&latched)
    let left = latched.handle(.stateChanged(nil), now: Fixture.at(0.1))
    #expect(left == [.show(.suspended)])
    #expect(latched.state == .unready(.suspended))
    let tap = latched.handle(Fixture.micTapped(ready: false, reason: .suspended), now: Fixture.at(0.2))
    #expect(tap == [.hop(.suspended)])
  }

  @Test("stateChanged not ready while pressing or latched gives up with the record's reason")
  func notReadyWhilePressing() {
    var handshake = PressHandshake()
    _ = Fixture.pressed(&handshake)
    let closed = handshake.handle(
      .stateChanged(Fixture.record(.closed, micLive: false, reason: .sessionOff)), now: epoch
    )
    #expect(closed == [.show(.sessionOff)])
    #expect(handshake.state == .unready(.sessionOff))
    var latched = PressHandshake()
    _ = Fixture.foreignViaLatch(&latched)
    let lapsed = latched.handle(.stateChanged(Fixture.record(.open)), now: Fixture.at(ListeningState.lease + 1))
    #expect(lapsed == [.show(.suspended)])
    #expect(latched.state == .unready(.suspended))
  }

  @Test("stateChanged at rest: not ready shows the reason, ready again is idle; a stop out keeps waiting")
  func stateAtRest() {
    var handshake = PressHandshake()
    let closed = handshake.handle(.stateChanged(Fixture.record(.opening, micLive: false)), now: epoch)
    #expect(closed == [.show(.opening)])
    #expect(handshake.state == .unready(.opening))
    let again = handshake.handle(.stateChanged(Fixture.record(.opening, micLive: false)), now: epoch)
    #expect(again == [.nothing], "the heartbeat's repeat of the record is not another refusal")
    let gone = handshake.handle(.stateChanged(nil), now: epoch)
    #expect(gone == [.show(.sessionOff)])
    let open = handshake.handle(.stateChanged(Fixture.record(.open)), now: epoch)
    #expect(open == [.nothing])
    #expect(handshake.isIdle)
    let still = handshake.handle(.stateChanged(Fixture.record(.open)), now: epoch)
    #expect(still == [.nothing])
    var stopping = PressHandshake()
    let dictation = Fixture.owned(&stopping, phase: .recording)
    _ = stopping.handle(Fixture.micTapped(phase: .recording, inFlight: dictation), now: Fixture.at(5))
    let stop = UUID()
    _ = stopping.handle(.stopSent(id: stop, at: Fixture.at(5)), now: Fixture.at(5))
    let kept = stopping.handle(.stateChanged(Fixture.record(.closing, micLive: false)), now: Fixture.at(5.1))
    #expect(kept == [.nothing])
    #expect(stopping.state == .stopping(id: stop, dictation: dictation, sentAt: Fixture.at(5), resent: false))
    let dead = stopping.handle(.stateChanged(nil), now: Fixture.at(5.2))
    #expect(dead == [.nothing])
    #expect(stopping.stopID == stop)
  }
}
