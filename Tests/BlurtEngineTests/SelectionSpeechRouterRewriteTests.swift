import Foundation
import Testing

@testable import BlurtEngine

/// The router carrying out a Rewrite Selection press end to end: the spoken
/// instruction recorded by the session, the rewrite, and the paste through the
/// session's own injector.
@MainActor
@Suite("SelectionSpeechRouter · Rewrite", .timeLimit(.minutes(1)))
struct SelectionSpeechRouterRewriteTests {
  /// A rewrite press's router, what it reported, and the injector it pasted through.
  @MainActor
  private struct Rig {
    let router: SelectionSpeechRouter
    let events: JobEvents
    let injector: StubInjector
    let phases: Task<Void, Never>

    /// What the pill showed after "Rewriting", once the rewrite has ended.
    func outcomes() async throws -> [OverlayUIState?] {
      try await events.outcomes(after: .rewriting, stopping: phases)
    }
  }

  private let defaults = freshDefaults()

  /// Runs one held rewrite press of right ⌥ over "hey all", the session
  /// transcribing the instruction as "Make it more formal.", up to the
  /// rewriter's call. The rig's events record what the pill was told.
  private func rewrite(
    _ rewriter: StubRewriter, injectorError: (any Error & Sendable)? = nil
  ) async throws -> Rig {
    let fixture = makeSession(mode: .transcript("Make it more formal."))
    let clock = TestClock()
    await fixture.injector.setError(injectorError)
    let router = SelectionSpeechRouter(
      session: fixture.session,
      speaker: GatedSpeaker(),
      rewriter: rewriter,
      composer: MessageComposer(gateway: .unused),
      planner: VoiceCommandPlanner(gateway: .unused),
      readSelection: { "hey all" },
      defaults: defaults,
      clock: clock
    )
    TriggerKeyStyleStore(defaults: defaults).setChoice(.rewrite, for: .rightOption)
    let events = JobEvents(watching: router)
    let phases = try await speakHeldPress(router, on: fixture, clock: clock)
    try await waitUntil { !rewriter.calls.isEmpty }
    return Rig(router: router, events: events, injector: fixture.injector, phases: phases)
  }

  @Test("the spoken instruction rewrites the selection, pasted over it with no separator")
  func pastesRewrite() async throws {
    let rewriter = StubRewriter(reply: "Dear all,")
    let rig = try await rewrite(rewriter)
    let injector = rig.injector
    #expect(try await rig.outcomes() == [.pasted])
    #expect(rewriter.calls == [RewriteCall(selection: "hey all", request: "Make it more formal.")])
    #expect(await injector.inserted == ["Dear all,"])
    // Nothing for the separator to go on: the paste replaces, never follows.
    #expect(await injector.insertedPrior == [nil])
    #expect(await injector.insertedWindowTitles == [nil])
  }

  @Test("with nothing editable focused, the rewrite is a quiet Copied, as a dictation's would be")
  func noTargetIsQuiet() async throws {
    let rig = try await rewrite(StubRewriter(reply: "Dear all,"), injectorError: BlurtError.noEditableTarget)
    #expect(try await rig.outcomes() == [.noTarget])
  }

  @Test("a failed rewrite pastes nothing and shows the error")
  func failureShowsError() async throws {
    let rig = try await rewrite(StubRewriter(error: GatewayReplyError.truncated))
    #expect(try await rig.outcomes() == [.error(message: "The response was incomplete. Try a shorter request.")])
    #expect(await rig.injector.inserted.isEmpty)
  }

  @Test("a missing key is a setup state, as it is for a dictation: the pill goes calm, not red")
  func missingKeyIsCalm() async throws {
    let rig = try await rewrite(StubRewriter(error: BlurtError.apiKeyMissing))
    #expect(try await rig.outcomes() == [.idle])
  }

  /// A request the system dropped (a network switch, sleep) answers
  /// `URLError.cancelled` though nobody cancelled the rewrite. Taking that for an
  /// abandoned press left the pill on Rewriting and the router owning it (#342).
  @Test("a cancelled-looking error on a rewrite nobody cancelled fails it, rather than leaving the pill on Rewriting")
  func strayCancellation() async throws {
    let dropped = URLError(.cancelled)
    let rig = try await rewrite(StubRewriter(error: dropped))
    #expect(try await rig.outcomes() == [.error(message: dropped.localizedDescription)])
    #expect(await rig.injector.inserted.isEmpty)
    #expect(!rig.router.ownsPill, "the router let the pill go, so the next press can dictate")
  }

  @Test("a press while the model is still writing abandons the rewrite: nothing pasted, one end, no late one")
  func pressAbandons() async throws {
    let rig = try await rewrite(StubRewriter(hangs: true))
    let resetsBefore = rig.events.resets
    // The dictation key: it dictates, and the rewrite is gone at once.
    rig.router.press(key: .rightCommand)
    #expect(rig.events.pills == [.rewriting, nil])
    try await Task.sleep(for: .milliseconds(100))  // wall-clock-ok: absence check: a slow runner can only make it pass
    rig.phases.cancel()
    #expect(rig.events.pills == [.rewriting, nil])
    #expect(rig.events.resets == resetsBefore)
    #expect(await rig.injector.inserted.isEmpty)
  }
}
