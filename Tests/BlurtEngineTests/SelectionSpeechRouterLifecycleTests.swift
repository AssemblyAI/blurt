import Foundation
import Synchronization
import Testing

@testable import BlurtEngine

/// The router around a read that's stopped, replaced or styled — with a speaker
/// that plays until stopped — and its timers, stepped on a test clock by every
/// test that depends on one.
@MainActor
@Suite("SelectionSpeechRouter lifecycle", .timeLimit(.minutes(1)))
struct SelectionSpeechRouterLifecycleTests {
  /// A router under test, what it reported, and the session behind it.
  private struct Rig {
    let router: SelectionSpeechRouter
    let events: Events
    let fixture: SessionFixture
  }

  private let defaults = freshDefaults()

  /// A router over `speaker`, the selection read returning `selection()` each
  /// time, recording every callback it makes.
  private func router(
    _ speaker: GatedSpeaker,
    selection: @escaping @Sendable () -> String? = { "Hello there." },
    // wall-clock-ok: the production clock, for tests that aren't about its timers
    clock: any Clock<Duration> = ContinuousClock()
  ) -> Rig {
    let fixture = makeSession()
    let router = SelectionSpeechRouter(
      session: fixture.session,
      speaker: speaker,
      rewriter: SelectionRewriter(gateway: .unused),
      composer: MessageComposer(gateway: .unused),
      planner: VoiceCommandPlanner(gateway: .unused),
      readSelection: selection,
      defaults: defaults,
      clock: clock
    )
    let events = Events()
    router.speechStarted = { events.started += 1 }
    router.speechEnded = { events.ended += 1 }
    router.speechLevel = { events.levels.append($0) }
    router.speechFailed = { _ in events.failures += 1 }
    router.resetGate = { events.resets += 1 }
    return Rig(router: router, events: events, fixture: fixture)
  }

  /// A tap of left ⌥ (reading aloud by default): press, then the gate's latch.
  private func tapRead(_ router: SelectionSpeechRouter) {
    router.press(key: .leftOption)
    router.keyLatched()
  }

  /// Starts a tapped read, waits for the speaker to be playing it, then stops it
  /// with a second press of the read key.
  private func readThenStop(_ router: SelectionSpeechRouter, _ speaker: GatedSpeaker) async throws {
    tapRead(router)
    try await waitUntil { speaker.calls.count == 1 }
    router.press(key: .leftOption)
  }

  /// Presses the read key, waits for its hold timer to park on `clock`, then
  /// advances virtual time to `remaining` before the hold fires.
  private func press(_ router: SelectionSpeechRouter, on clock: TestClock, stoppingShortBy remaining: Duration) async {
    let hold = SelectionSpeechRouting.holdDelay
    router.press(key: .leftOption)
    await clock.waitUntilSleeping(for: hold)
    clock.advance(by: hold - remaining)
  }

  // MARK: - E1: interrupted reads

  @Test("a stopped read ends once, at once, and its late unwinding changes nothing")
  func stopEndsOnce() async throws {
    let speaker = GatedSpeaker()
    let rig = router(speaker)
    let (router, events) = (rig.router, rig.events)
    try await readThenStop(router, speaker)
    #expect(events.ended == 1)
    #expect(!router.ownsPill)
    try await waitUntil { speaker.cancellations == 1 }
    try await Task.sleep(for: .milliseconds(50))  // wall-clock-ok: absence check: a slow runner can only make it pass
    #expect(events.ended == 1, "the cancelled task's end mustn't report again")
    #expect(events.failures == 0, "a stop is not a failure")
  }

  @Test("a stopped read's late end can't end the read that replaced it")
  func lateEndSparesTheNewerRead() async throws {
    let speaker = GatedSpeaker()
    let rig = router(speaker)
    let (router, events) = (rig.router, rig.events)
    try await readThenStop(router, speaker)
    tapRead(router)
    try await waitUntil { speaker.calls.count == 2 && speaker.cancellations == 1 }
    try await Task.sleep(for: .milliseconds(50))  // wall-clock-ok: absence check: a slow runner can only make it pass
    #expect(events.started == 2)
    #expect(events.ended == 1)
    #expect(router.ownsPill)
  }

  @Test("a level from a read that's over never reaches the pill")
  func lateLevelsAreDropped() async throws {
    let speaker = GatedSpeaker()
    let rig = router(speaker)
    let (router, events) = (rig.router, rig.events)
    try await readThenStop(router, speaker)
    let atEnd = events.levels
    try await waitUntil { speaker.cancellations == 1 }
    try await Task.sleep(for: .milliseconds(50))  // wall-clock-ok: absence check: a slow runner can only make it pass
    #expect(atEnd.last == 0, "the end zeroes the meter")
    #expect(events.levels == atEnd, "the stopped speaker's late level was dropped")
  }

  @Test("the dictation key stopping a read leaves the gate of the dictation it starts alone")
  func stopKeepsTheNewDictationsGate() async throws {
    let speaker = GatedSpeaker()
    let rig = router(speaker)
    let (router, events) = (rig.router, rig.events)
    tapRead(router)
    try await waitUntil { speaker.calls.count == 1 }
    let resets = events.resets
    router.press(key: .rightCommand)
    try await waitUntil { speaker.cancellations == 1 }
    try await Task.sleep(for: .milliseconds(50))  // wall-clock-ok: absence check: a slow runner can only make it pass
    #expect(events.resets == resets, "the stopped read must not reset the dictation's gate")
    #expect(events.ended == 1)
  }

  // MARK: - E4: styles and samples

  @Test("each press reads with the style set at that moment")
  func styleChangesReachTheNextRead() async throws {
    let speaker = GatedSpeaker()
    let rig = router(speaker)
    let router = rig.router
    tapRead(router)
    try await waitUntil { speaker.calls.count == 1 }
    speaker.finishAll()
    try await waitUntil { !router.ownsPill }
    defaults.set(2.0, forKey: ReadAloudStyleStore.speedDefaultsKey)
    defaults.set("aai-hoyt", forKey: ReadAloudStyleStore.voiceDefaultsKey)
    tapRead(router)
    try await waitUntil { speaker.calls.count == 2 }
    #expect(speaker.calls[0].style.rate == 1)
    #expect(speaker.calls[1].style == ReadAloudStyle(rate: 2, skipsJargon: true, voiceID: "aai-hoyt"))
  }

  @Test("an answer reads with the style set when it's asked")
  func styleReachesTheAnswer() async throws {
    let speaker = GatedSpeaker()
    // Both of the press's timers — the hold that makes it an ask, and the beat
    // before the answer's start — are stepped, not waited out: each was a real
    // timer behind a bounded poll.
    let clock = TestClock()
    let rig = router(speaker, clock: clock)
    let (router, fixture) = (rig.router, rig.fixture)
    TriggerKeyStyleStore(defaults: defaults).setChoice(.ask, for: .leftControl)
    defaults.set(1.5, forKey: ReadAloudStyleStore.speedDefaultsKey)
    let phases = try await startAsk(on: router, fixture: fixture, speaker: speaker, clock: clock)
    defer { phases.cancel() }
    #expect(speaker.calls[0].kind == "answer: Hello world.")
    #expect(speaker.calls[0].style.rate == 1.5)
    // The answer's start (pill and chime) waits a beat after the ask's end, so
    // the two chimes don't run together; then it comes.
    let gap = SelectionSpeechRouter.answerCueGap
    await clock.waitUntilSleeping(for: gap)
    clock.advance(by: gap - .milliseconds(1))
    await Task.yield()
    #expect(rig.events.started == 0, "the answer started before the beat")
    clock.advance(by: .milliseconds(1))
    try await waitUntil { rig.events.started == 1 }
  }

  @Test("a newer sample cuts off the older one without a failure, and a sample shows no pill")
  func samples() async throws {
    let speaker = GatedSpeaker()
    let rig = router(speaker)
    let (router, events) = (rig.router, rig.events)
    router.previewSample()
    try await waitUntil { speaker.calls.count == 1 }
    router.previewSample()
    try await waitUntil { speaker.calls.count == 2 && speaker.cancellations == 1 }
    try await Task.sleep(for: .milliseconds(50))  // wall-clock-ok: absence check: a slow runner can only make it pass
    #expect(events.failures == 0)
    #expect(events.started == 0 && events.ended == 0)
  }

  @Test("a failed sample is reported")
  func failedSample() async throws {
    let speaker = GatedSpeaker(fails: true)
    let rig = router(speaker)
    let (router, events) = (rig.router, rig.events)
    router.previewSample()
    try await waitUntil { events.failures == 1 }
  }

  // MARK: - E5: the hold timer

  /// On a `TestClock`, not the wall clock: under a loaded CI run the real
  /// 300 ms timer's task could be starved past `waitUntil`'s 5 s budget
  /// (AssemblyAI/blurt#370), and a lower bound on elapsed wall time says
  /// nothing a virtual one doesn't say exactly.
  @Test("a held read starts once the key has been down for the hold delay")
  func heldReadStartsAfterTheDelay() async throws {
    let speaker = GatedSpeaker()
    let clock = TestClock()
    let rig = router(speaker, clock: clock)
    let (router, events) = (rig.router, rig.events)
    await press(router, on: clock, stoppingShortBy: .milliseconds(1))
    #expect(clock.sleepingFor == [.milliseconds(1)], "the hold fired before its delay was up")
    #expect(events.started == 0)
    clock.advance(by: .milliseconds(1))
    try await waitUntil { events.started == 1 }
  }

  @Test("a press's leftover timer can't mark the next press as a hold early")
  func leftoverTimerIsCancelled() async throws {
    let speaker = GatedSpeaker()
    let reads = Counter()
    // The first press finds nothing selected; the second finds text.
    let clock = TestClock()
    let rig = router(speaker, selection: { reads.next() == 1 ? nil : "Hello there." }, clock: clock)
    let (router, events) = (rig.router, rig.events)
    let hold = SelectionSpeechRouting.holdDelay
    await press(router, on: clock, stoppingShortBy: .milliseconds(150))
    router.press(key: .leftOption)
    await clock.waitUntilSleeping(for: hold)
    // The first press's timer, 150 ms from firing, is gone: only the second's
    // full delay is left.
    #expect(clock.sleepingFor == [hold], "the first press's timer outlived the second press")
    clock.advance(by: hold)
    try await waitUntil { events.started == 1 }
  }
}

extension SelectionSpeechRouterLifecycleTests {
  @Test("a replaced read or preview cannot report a late transport error", arguments: [false, true])
  func replacedSpeechFailureIsIgnored(preview: Bool) async throws {
    let speaker = GatedSpeaker(cancellationError: URLError(.cancelled))
    defer { speaker.finishAll() }
    let rig = router(speaker)
    let router = rig.router
    if preview { router.previewSample() } else { tapRead(router) }
    try await waitUntil { speaker.calls.count == 1 }
    let previous = try #require(preview ? router.preview : router.speech)

    if preview {
      router.previewSample()
    } else {
      router.press(key: .leftOption)
      tapRead(router)
    }
    try await waitUntil { speaker.calls.count == 2 }
    await previous.value

    #expect(rig.events.failures == 0)
    #expect(router.ownsPill == !preview)
    #expect(rig.events.started == (preview ? 0 : 2))
    #expect(rig.events.ended == (preview ? 0 : 1))
  }

  @Test("stopPreview, Escape, and starting a key press each cancel an active voice preview")
  func previewCancelsOnStopEscapeAndPress() async throws {
    let speaker = GatedSpeaker()
    let rig = router(speaker)
    let router = rig.router

    router.previewSample()
    try await waitUntil { speaker.calls.count == 1 }
    router.stopPreview()
    try await waitUntil { speaker.cancellations == 1 }

    router.previewSample()
    try await waitUntil { speaker.calls.count == 2 }
    router.escape()
    try await waitUntil { speaker.cancellations == 2 }

    router.previewSample()
    try await waitUntil { speaker.calls.count == 3 }
    router.press(key: .rightCommand)
    try await waitUntil { speaker.cancellations == 3 }
    router.submit(.cancel)
  }

  @Test("an Ask cancelled before its start-cue delay skips speechEnded so no orphan stop chime plays")
  func earlyAskCancelSkipsSpeechEnded() async throws {
    let speaker = GatedSpeaker()
    let clock = TestClock()
    let rig = router(speaker, clock: clock)
    let (router, fixture) = (rig.router, rig.fixture)
    TriggerKeyStyleStore(defaults: defaults).setChoice(.ask, for: .leftControl)
    let phases = try await startAsk(on: router, fixture: fixture, speaker: speaker, clock: clock)
    defer { phases.cancel() }
    await clock.waitUntilSleeping(for: SelectionSpeechRouter.answerCueGap)
    router.escape()
    try await waitUntil { speaker.cancellations == 1 }
    #expect(rig.events.started == 0)
    #expect(rig.events.ended == 0)
  }

  private func startAsk(
    on router: SelectionSpeechRouter,
    fixture: SessionFixture,
    speaker: GatedSpeaker,
    clock: TestClock
  ) async throws -> Task<Void, Never> {
    let phases = await wirePhases(of: fixture, to: router)
    router.press(key: .leftControl)
    await clock.waitUntilSleeping(for: SelectionSpeechRouting.holdDelay)
    clock.advance(by: SelectionSpeechRouting.holdDelay)
    try await waitForMicStart(fixture)
    router.submit(.release)
    try await waitUntil { speaker.calls.count == 1 }
    return phases
  }
}
