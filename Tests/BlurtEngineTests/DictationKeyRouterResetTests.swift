import Testing

@testable import BlurtEngine

/// What a `reset()` leaves behind: a trigger still held is inert until it is let
/// go, every other key works at once, and Escape, an ordinary key, resets nothing.
@Suite("DictationKeyRouter reset")
struct DictationKeyRouterResetTests {
  private let trigger = TriggerKey.rightCommand.keyCode
  private let otherModifier = TriggerKey.rightOption.keyCode

  @Test(
    "a trigger held through a reset can't re-start until let go, even past a second reset", arguments: [false, true])
  func heldTriggerReReportIsInert(resetAgain: Bool) {
    // `flagsChanged` re-reports a held key's bit; after a reset cleared the
    // edge tracker, that re-report would read as a fresh press and start a
    // dictation right after the one that ended.
    var router = DictationKeyRouter(keys: [trigger])
    #expect(router.handle(.down(trigger), at: .zero) == .start)
    let discarded = router.reset()
    #expect(discarded)
    if resetAgain {
      let discardedAgain = router.reset()
      #expect(!discardedAgain)
    }
    #expect(router.handle(.down(trigger), at: .milliseconds(200)) == .ignore)
    #expect(router.handle(.up(trigger), at: .seconds(1)) == .ignore)
    #expect(router.handle(.down(trigger), at: .seconds(2)) == .start)
  }

  @Test("dropped-event recovery releases a held-through key the flags say is up")
  func recoveryReleasesHeldThroughKey() {
    var router = DictationKeyRouter(keys: [trigger])
    #expect(router.handle(.down(trigger), at: .zero) == .start)
    router.reset()
    router.recoverFromDroppedEvents(heldFlags: 0)
    #expect(router.handle(.down(trigger), at: .seconds(1)) == .start)
  }

  @Test("a reset frees the router: another trigger works at once")
  func resetClearsTheActiveKey() {
    var router = DictationKeyRouter(keys: [trigger, otherModifier])
    #expect(router.handle(.down(otherModifier), at: .zero) == .start)
    router.reset()
    #expect(router.activeKeyCode == nil)
    #expect(router.handle(.down(trigger), at: .milliseconds(200)) == .start)
  }

  @Test("Escape is an ordinary key: it never ends a latched recording")
  func escapeLeavesALatchedRecording() {
    let escape = 53
    var router = DictationKeyRouter(keys: [trigger])
    #expect(router.handle(.down(trigger), at: .zero) == .start)
    #expect(router.handle(.up(trigger), at: .milliseconds(200)) == .latch)
    #expect(router.handle(.keyDown(keyCode: escape), at: .seconds(1)) == .ignore)
    #expect(router.handle(.down(trigger), at: .seconds(2)) == .ignore)
    #expect(router.handle(.up(trigger), at: .milliseconds(2_100)) == .stop)
  }
}
