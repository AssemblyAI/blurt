import Foundation
import Testing

@testable import BlurtEngine

/// The router carrying out a Control Your Mac press end to end: the spoken
/// command recorded by the session, the plan, each step performed, and a typed
/// step pasted through the session's own injector.
@MainActor
@Suite("SelectionSpeechRouter · Command", .timeLimit(.minutes(1)))
struct SelectionSpeechRouterCommandTests {
  @MainActor
  private struct Rig {
    let router: SelectionSpeechRouter
    let events: JobEvents
    let injector: StubInjector
    let performer: StubPerformer
    let phases: Task<Void, Never>
    /// What the router logged, one line per command or complaint (`recordingLog`).
    let logged: StringListBox

    /// What the pill showed after "Working", once the command has ended.
    func outcomes() async throws -> [OverlayUIState?] {
      try await events.outcomes(after: .commanding, stopping: phases)
    }
  }

  private static let slackSearch: [VoiceCommandStep] = [
    .openApp("Slack"), .shortcut(KeyChord(modifiers: .command, key: .character("k"))), .type("budget"),
  ]

  private let defaults = freshDefaults()

  /// A log that records each command as "command → outcome" and each
  /// complaint as "complaint about command", in place of the developer-mode log.
  private static func recordingLog(into box: StringListBox) -> CommandLogSink {
    CommandLogSink(
      command: { record in box.append("\(record.command) → \(record.outcome.map { "\($0)" } ?? "abandoned")") },
      feedback: { said, about in box.append("\(said) about \(about?.command ?? "nothing")") }
    )
  }

  /// Runs one held command press of right ⌥, the session transcribing the
  /// command as "Open Slack and search for budget.", up to the planner's call.
  private func command(
    _ planner: StubPlanner,
    performer: StubPerformer = StubPerformer(),
    injectorError: (any Error & Sendable)? = nil
  ) async throws -> Rig {
    let rig = try await press(
      saying: "Open Slack and search for budget.", planner, performer: performer, injectorError: injectorError
    )
    try await waitUntil { !planner.calls.isEmpty }
    return rig
  }

  /// One held command press of right ⌥ transcribed as `said`, returned as
  /// soon as the key is up.
  private func press(
    saying said: String,
    _ planner: StubPlanner,
    performer: StubPerformer = StubPerformer(),
    injectorError: (any Error & Sendable)? = nil
  ) async throws -> Rig {
    let fixture = makeSession(mode: .transcript(said))
    let clock = TestClock()
    await fixture.injector.setError(injectorError)
    let router = SelectionSpeechRouter(
      session: fixture.session,
      speaker: GatedSpeaker(),
      rewriter: SelectionRewriter(gateway: .unused),
      composer: MessageComposer(gateway: .unused),
      planner: planner,
      performer: performer,
      readSelection: { nil },
      defaults: defaults,
      clock: clock
    )
    let logged = StringListBox()
    router.commandLog = Self.recordingLog(into: logged)
    TriggerKeyStyleStore(defaults: defaults).setChoice(.command, for: .rightOption)
    let events = JobEvents(watching: router)
    let phases = try await speakHeldPress(router, on: fixture, clock: clock)
    return Rig(
      router: router,
      events: events,
      injector: fixture.injector,
      performer: performer,
      phases: phases,
      logged: logged
    )
  }

  @Test("the spoken command is planned with what's on screen, then each step runs in order and the pill says Done")
  func runsSteps() async throws {
    let planner = StubPlanner(steps: Self.slackSearch)
    let screen = ScreenContext(
      appName: "Safari", windowTitle: "Start Page", elements: [.init(id: 1, kind: "button", label: "Back")]
    )
    let rig = try await command(planner, performer: StubPerformer(screen: screen))
    #expect(try await rig.outcomes() == [.done])
    #expect(planner.calls == [StubPlanner.Call(command: "Open Slack and search for budget.", context: screen)])
    // Read once, at the release, while the command transcribed: not again to plan.
    #expect(rig.performer.screenReads == 1)
    #expect(rig.performer.performed == Array(Self.slackSearch.prefix(2)))
    // Typed where focus is now — in Slack — not back in the app the press
    // captured, and without touching the target the next press will pin.
    #expect(await rig.injector.insertedAtFocus == ["budget"])
    #expect(await rig.injector.inserted.isEmpty)
    // One pin, the press's own: the typed step set none.
    #expect(await rig.injector.targets.count == 1)
    // Logged through the router's own log, before the pill showed the outcome.
    #expect(rig.logged.values == ["Open Slack and search for budget. → done"])
  }

  @Test("a typed step with nothing editable focused ends the command there, as a quiet Copied")
  func typedToClipboardStops() async throws {
    let planner = StubPlanner(steps: [.type("budget"), .shortcut(KeyChord(modifiers: [], key: .code(0x24)))])
    let rig = try await command(planner, injectorError: BlurtError.noEditableTarget)
    #expect(try await rig.outcomes() == [.noTarget])
    #expect(rig.performer.performed.isEmpty)
  }

  @Test("a step that fails ends the command and names the app on the pill")
  func failedStepNamesApp() async throws {
    let planner = StubPlanner(steps: [
      .openApp("Figma"), .shortcut(KeyChord(modifiers: .command, key: .character("n"))),
    ])
    let rig = try await command(planner, performer: StubPerformer(error: VoiceCommandError.appNotFound("Figma")))
    #expect(
      try await rig.outcomes() == [
        .error(
          message: "No app named Figma is installed.",
          notice: PillNotice(subject: "Figma", predicate: "isn’t installed")
        )
      ])
    #expect(rig.performer.performed.isEmpty)
  }

  @Test("the performer hears of the command when its press proves itself, and again when it's over")
  func lifecycle() async throws {
    let performer = StubPerformer()
    let rig = try await command(StubPlanner(steps: [.media(.mute)]), performer: performer)
    #expect(try await rig.outcomes() == [.done])
    try await waitUntil { performer.events.count == 2 }
    #expect(performer.events == ["starting", "ended"])
  }

  @Test("an abandoned command still tells the performer it's over")
  func abandonedLifecycle() async throws {
    let performer = StubPerformer()
    let rig = try await command(StubPlanner(steps: [.media(.mute)], hangs: true), performer: performer)
    rig.router.press(key: .rightCommand)
    try await waitUntil { performer.events.count == 2 }
    rig.phases.cancel()
    #expect(performer.events == ["starting", "ended"])
  }

  @Test("a failure's public log kind names the error's case, never what it carries")
  func logKind() {
    #expect(
      VoiceCommandRun.logName(of: VoiceCommandError.unsafeURL("https://evil.example/?q=secret"))
        == "VoiceCommandError.unsafeURL")
    #expect(VoiceCommandRun.logName(of: VoiceCommandError.notUnderstood) == "VoiceCommandError.notUnderstood")
  }

  @Test("a complaint about the last command is noted, not planned")
  func complaintIsNoted() async throws {
    let planner = StubPlanner(steps: [.media(.mute)])
    let rig = try await press(saying: "That last command didn't work.", planner)
    try await waitUntil { rig.events.pills.contains(.noted) }
    rig.phases.cancel()
    #expect(planner.calls.isEmpty)
    #expect(!rig.router.ownsPill)
    // Logged as a complaint, about no command: this router has run none.
    #expect(rig.logged.values == ["That last command didn't work. about nothing"])
  }

  @Test("each step is recorded as it runs: how it ran, and the error that stopped the rest")
  func stepRecords() async throws {
    let fixture = makeSession(mode: .transcript("x"))
    func run(_ performer: StubPerformer) -> VoiceCommandRun {
      VoiceCommandRun(planner: StubPlanner(), performer: performer, typingThrough: fixture.session)
    }
    let ran = VoiceCommandRun.StepLog()
    let screen = ScreenContext(appName: "Mail", elements: [.init(id: 4, kind: "button", label: "Reply")])
    _ = try await run(StubPerformer()).perform([.pressElement(4), .type("hi")], in: screen, recording: ran)
    #expect(ran.records.map(\.step) == ["press #4 (button \"Reply\")", "type \"hi\""])
    #expect(ran.records.map(\.how) == ["stubbed", "pasted"])
    #expect(ran.records.allSatisfy { $0.error == nil })

    let failed = VoiceCommandRun.StepLog()
    let refusing = run(StubPerformer(error: VoiceCommandError.appNotFound("Figma")))
    await #expect(throws: VoiceCommandError.self) {
      try await refusing.perform([.openApp("Figma"), .media(.mute)], in: screen, recording: failed)
    }
    #expect(failed.records.map(\.step) == ["open_app Figma"])
    #expect(failed.records.first?.error == "No app named Figma is installed.")

    // Failing partway: the steps before it ran and are recorded as they ran,
    // the one that failed carries its error, and the rest never start.
    let partway = VoiceCommandRun.StepLog()
    let performer = StubPerformer(error: VoiceCommandError.elementGone, failingAt: 1)
    let stopping = run(performer)
    await #expect(throws: VoiceCommandError.elementGone) {
      try await stopping.perform([.media(.mute), .pressElement(4), .media(.playPause)], in: screen, recording: partway)
    }
    #expect(performer.performed == [.media(.mute)])
    #expect(partway.records.map(\.step) == ["media mute", "press #4 (button \"Reply\")"])
    #expect(partway.records.map(\.error) == [nil, "That control isn’t there any more."])
  }

  @Test("a missing key is a setup state, as it is for a dictation: the pill goes calm, not red")
  func missingKeyIsCalm() async throws {
    let rig = try await command(StubPlanner(error: BlurtError.apiKeyMissing))
    #expect(try await rig.outcomes() == [.idle])
  }

  @Test("a cancelled-looking error on a command nobody cancelled fails it, rather than leaving the pill on Working")
  func strayCancellation() async throws {
    let rig = try await command(StubPlanner(error: URLError(.cancelled)))
    let outcomes = try await rig.outcomes()
    #expect(outcomes.count == 1)
    guard case .error = outcomes.first else {
      Issue.record("expected a failure, got \(outcomes)")
      return
    }
    #expect(!rig.router.ownsPill)
    #expect(rig.performer.events.last == "ended")
  }

  @Test("a command longer than any command is never planned: something overheard, not said to Blurt")
  func overheardIsNotPlanned() async throws {
    let planner = StubPlanner(steps: [.media(.mute)])
    let broadcast = String(repeating: "and the results are coming in tonight ", count: 10)
    let rig = try await press(saying: broadcast, planner)
    let outcomes = try await rig.outcomes()
    #expect(planner.calls.isEmpty)
    guard case .error = outcomes.first else {
      Issue.record("expected a refusal, got \(outcomes)")
      return
    }
  }

  @Test("a press while the command is planning abandons it: nothing run, one end, no late one")
  func pressAbandons() async throws {
    let rig = try await command(StubPlanner(steps: Self.slackSearch, hangs: true))
    let resetsBefore = rig.events.resets
    rig.router.press(key: .rightCommand)
    #expect(rig.events.pills == [.commanding, nil])
    #expect(!rig.router.ownsPill)
    try await Task.sleep(for: .milliseconds(100))  // wall-clock-ok: absence check: a slow runner can only make it pass
    rig.phases.cancel()
    #expect(rig.events.pills == [.commanding, nil])
    #expect(rig.events.resets == resetsBefore)
    #expect(rig.performer.performed.isEmpty)
    #expect(await rig.injector.inserted.isEmpty)
  }
}
