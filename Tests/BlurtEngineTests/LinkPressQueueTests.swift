import Testing

@testable import BlurtEngine

/// The dictation link's press queue (#602): presses run in link order, and a
/// press queued behind a hand-back runs only if focus came back — the #556 fix,
/// which dropped a queued press rather than dictate into Blurt's own window.
/// The hand-back is a gate the test opens with the answer it wants, so nothing
/// here touches AppKit or waits on real time.
@Suite("LinkPressQueue", .timeLimit(.minutes(1)))
@MainActor
struct LinkPressQueueTests {
  /// The queue, what it pressed (by name, in order), and how often it gave up.
  @MainActor
  final class Rig {
    let queue = LinkPressQueue()
    var pressed: [String] = []
    var failedReturns = 0

    /// Opens a link: hands focus back through `handBack`, or presses at once.
    func open(_ name: String, handBack: LinkPressQueue.HandBack? = nil) {
      queue.run(
        handBack: handBack,
        onFailedReturn: { self.failedReturns += 1 },
        press: { self.pressed.append(name) }
      )
    }

    /// Waits until every press queued so far has run or been dropped.
    func drain() async {
      while let pending = queue.pending {
        await pending.value
      }
    }
  }

  /// A hand-back that parks on `gate` once entered, then answers `focusCameBack`.
  private static func handBack(through gate: Gate, focusCameBack: Bool) -> LinkPressQueue.HandBack {
    {
      await gate.enter()
      return focusCameBack
    }
  }

  @Test("a link that didn't take focus presses at once")
  func noHandBackPressesAtOnce() {
    let rig = Rig()
    rig.open("start")
    #expect(rig.pressed == ["start"])
    #expect(rig.queue.pending == nil)
  }

  @Test("a press queued behind a hand-back runs after it, once focus is back")
  func queuedPressRunsAfterSuccessfulHandBack() async {
    let rig = Rig()
    let gate = Gate()
    rig.open("start", handBack: Self.handBack(through: gate, focusCameBack: true))
    await gate.waitUntilEntered()
    rig.open("stop")
    #expect(rig.pressed.isEmpty, "nothing runs while focus is on its way back")

    gate.allowToFinish()
    await rig.drain()
    #expect(rig.pressed == ["start", "stop"])
    #expect(rig.failedReturns == 0)
  }

  @Test("a press queued behind a hand-back that timed out is dropped, not dictated into Blurt")
  func queuedPressIsDroppedAfterFailedHandBack() async {
    let rig = Rig()
    let gate = Gate()
    rig.open("start", handBack: Self.handBack(through: gate, focusCameBack: false))
    await gate.waitUntilEntered()
    rig.open("stop")

    gate.allowToFinish()
    await rig.drain()
    // Without the `focusReturnSucceeded` guard, "stop" would run here (#556).
    #expect(rig.pressed.isEmpty)
    #expect(rig.failedReturns == 1)
  }

  @Test("presses queued behind a hand-back keep the order their links were opened in")
  func queuedPressesKeepTheirOrder() async {
    let rig = Rig()
    let gate = Gate()
    rig.open("first", handBack: Self.handBack(through: gate, focusCameBack: true))
    await gate.waitUntilEntered()
    rig.open("second")
    rig.open("third", handBack: Self.handBack(through: Gate(), focusCameBack: false))

    gate.allowToFinish()
    await rig.drain()
    // The third link's own hand-back is never asked for: it queued behind one.
    #expect(rig.pressed == ["first", "second", "third"])
    #expect(rig.failedReturns == 0)
  }

  @Test("once the queue empties, the next link starts afresh")
  func queueResetsWhenDrained() async {
    let rig = Rig()
    let gate = Gate()
    rig.open("start", handBack: Self.handBack(through: gate, focusCameBack: false))
    gate.allowToFinish()
    await rig.drain()
    #expect(rig.queue.pending == nil)

    rig.open("again")
    #expect(rig.pressed == ["again"])
  }
}
