import Foundation
import Synchronization
import Testing
import UIKit

@testable import BlurtiOSCore

// Leaving the screen with a stop out (DESIGN.md › The two processes: leaving
// with a stop out), apart from the rest of the lifecycle so neither crowds
// the other.
extension KeyboardLifecycleTests {
  /// How many `keyboard` signals the keyboard posted. Counted as each goes
  /// out (`SharedStore.onPost`), not as an observer hears it: Darwin delivery
  /// has no bound on a loaded runner, and a delivery late by 30 s failed this
  /// test in the merge queue with nothing wrong in the keyboard.
  nonisolated private final class Posts: Sendable {
    let count = Mutex(0)
    var seen: Int { count.withLock { $0 } }
  }

  @Test("leaving with a release of its own out: the command goes first, and presence holds until the app answers it")
  func leaveWaitsForStopAck() {
    let posts = Posts()
    let counted = SharedStore.scratch { signal in
      if signal == BlurtShared.Signal.keyboard { posts.count.withLock { $0 += 1 } }
    }
    counted.autoDictate = false
    let rig = KeyboardRig(store: counted)
    let model = rig.model
    // The grace never passes here, so only the answer can end presence.
    model.clock = TestClock()
    model.appeared()
    #expect(posts.seen == 1)
    let dictation = rig.latchRecording()
    model.disappeared()
    #expect(rig.commands.sent.map(\.kind) == [.press, .release])
    #expect(model.timers.leaving != nil)
    // The record still says on screen and the signal is unsent: the app's
    // watchdog, asked now, finds the owner there and releases nothing.
    #expect(counted.keyboardPresence?.onScreen == true)
    #expect(counted.keyboardSeenAt != nil)
    #expect(posts.seen == 1)
    // Asked as of the record's own stamp, not the wall clock: the rule under
    // test is the on-screen owner, and a slow runner (a sanitizer, the suites
    // in parallel) can age the record past the watchdog's bound by itself.
    let presence = counted.keyboardPresence
    #expect(
      !OwnerWatchdog.shouldRelease(
        inFlight: DictationRef(id: dictation, ownerProcessID: KeyboardProcess.id),
        presence: presence,
        now: presence?.seenAt ?? Date()
      ))
    rig.answer(.stopped(dictation))
    #expect(model.timers.leaving == nil)
    #expect(counted.keyboardPresence?.onScreen == false)
    #expect(counted.keyboardSeenAt == nil)
    #expect(posts.seen == 2)
  }

  @Test("with no answer, presence ends at the grace — the stop's own deadline — and not before")
  func leaveGrace() async {
    store.autoDictate = false
    let rig = KeyboardRig(store: store)
    let model = rig.model
    let clock = TestClock()
    model.clock = clock
    model.appeared()
    rig.latchRecording()
    model.disappeared()
    // The stop's own deadline tick aside, so the grace alone is what ends it.
    model.timers.cancelTicks()
    #expect(store.keyboardPresence?.onScreen == true)
    let grace = Duration.seconds(KeyboardModel.leaveGrace)
    #expect(await parked(on: clock, for: grace))
    // Short of the grace, the leave is still waiting on the clock.
    let short = Duration.milliseconds(100)
    clock.advance(by: grace - short)
    #expect(clock.sleepingFor == [short])
    #expect(store.keyboardPresence?.onScreen == true)
    clock.advance(by: short)
    #expect(await eventually { store.keyboardPresence?.onScreen == false })
    #expect(model.timers.leaving == nil && store.keyboardSeenAt == nil)
  }

  @Test("back on screen before the answer, the leave is dropped; detached with one pending, it lands at once")
  func leaveDroppedOrForced() {
    store.autoDictate = false
    let rig = KeyboardRig(store: store)
    let model = rig.model
    model.appeared()
    let dictation = rig.latchRecording()
    model.disappeared()
    model.appeared()
    #expect(model.timers.leaving == nil)
    rig.answer(.stopped(dictation))
    #expect(store.keyboardPresence?.onScreen == true)
    #expect(store.keyboardSeenAt != nil)
    // Nothing will be there to write the record later than the detach.
    let again = KeyboardRig(store: store)
    again.model.appeared()
    again.latchRecording()
    again.model.disappeared()
    #expect(again.model.timers.leaving != nil)
    again.model.detach()
    #expect(again.model.timers.leaving == nil)
    #expect(store.keyboardPresence?.onScreen == false)
  }

  @Test("an off-screen keyboard ignores Signal.result so Key.result stays for an active controller or clipboard relay")
  func offScreenControllerDoesNotConsumeResult() async {
    let offProxy = FakeProxy()
    let offRig = KeyboardRig(store: store, proxy: offProxy)
    offRig.model.appeared()
    let offController = UIInputViewController(nibName: nil, bundle: nil)
    offRig.model.attach(to: offController)
    offRig.model.disappeared()
    defer { offRig.model.detach() }
    #expect(!offRig.model.isOnScreen)

    let onProxy = FakeProxy()
    let onRig = KeyboardRig(store: store, proxy: onProxy)
    onRig.model.appeared()
    let onController = UIInputViewController(nibName: nil, bundle: nil)
    onRig.model.attach(to: onController)
    defer {
      onRig.model.disappeared()
      onRig.model.detach()
    }

    let spoken = DictationResult(id: UUID(), text: "spoken", deliveredAt: Date(), recipient: nil)
    store.write(spoken, forKey: BlurtShared.Key.result)
    offRig.model.resultArrived()
    #expect(offProxy.before.isEmpty)
    #expect(store.read(DictationResult.self, forKey: BlurtShared.Key.result)?.id == spoken.id)

    store.post(BlurtShared.Signal.result)
    #expect(await until { onProxy.before == "spoken" })
    #expect(offProxy.before.isEmpty)
  }
}
