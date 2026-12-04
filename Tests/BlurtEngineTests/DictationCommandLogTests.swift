import Foundation
import Testing

@testable import BlurtEngine

/// The Control Your Mac half of the developer-mode log: each command as it
/// ended, in `commands.jsonl`, and a failure in `errors.jsonl` too.
@Suite("DictationLog · Commands")
struct DictationCommandLogTests {
  private let screen = ScreenContext(
    appName: "Mail",
    windowTitle: "Inbox",
    elements: [.init(id: 4, kind: "button", label: "Reply"), .init(id: 7, kind: "row", label: "Lunch")],
    incomplete: true
  )

  /// `body` with a command log and an error log in a fresh temporary directory,
  /// removed when `body` returns — never the host's own `~/Library/Logs/Blurt`.
  private func withLogPair(_ body: (_ commands: URL, _ errors: URL) throws -> Void) throws {
    try withTemporaryDirectory(named: "BlurtLogTests") { directory in
      try body(directory.appending(path: "commands.jsonl"), directory.appending(path: "errors.jsonl"))
    }
  }

  @Test("a key that types no character is logged by the instruction's name for it, never an alias")
  func namedKeysAreSpelledAsTheInstructionSpellsThem() {
    // "enter", "backspace" and "esc" are accepted from a plan but never written
    // back: the log and the eval corpus spell the key as the instruction does.
    #expect(KeyChord("enter")?.spelled == "return")
    #expect(KeyChord("cmd+esc")?.spelled == "cmd+escape")
    #expect(KeyChord("backspace")?.spelled == "delete")
    #expect(KeyChord("shift+tab")?.spelled == "shift+tab")
    #expect(KeyChord("f5")?.spelled == "f5")
    // A code with no name is logged by its number.
    #expect(KeyChord(modifiers: [], key: .code(0x00)).spelled == "key 0")
  }

  @Test("an entry holds what was said, the screen, the plan with each element's label, and how it ended")
  func entry() {
    let steps: [VoiceCommandStep] = [
      .select(7), .pressElement(4), .type("On my way"),
      .shortcut(KeyChord(modifiers: [.command, .shift], key: .character("d"))),
      .openURL(URL(string: "https://example.com/a?b=c")!), .scroll(.down, element: nil),
    ]
    let entry = DictationLog.makeCommandEntry(
      .init(
        command: "reply to lunch saying on my way",
        context: screen,
        steps: steps,
        outcome: .done,
        failure: nil,
        duration: .milliseconds(1_234)
      ),
      now: Date(timeIntervalSince1970: 0)
    )
    #expect(entry.command == "reply to lunch saying on my way")
    #expect(entry.app == "Mail")
    #expect(entry.window == "Inbox")
    #expect(entry.elements == 2)
    #expect(entry.incomplete)
    #expect(
      entry.steps == [
        "select #7 (row \"Lunch\")", "press #4 (button \"Reply\")", "type \"On my way\"", "shortcut shift+cmd+d",
        "open_url https://example.com/a?b=c", "scroll down",
      ])
    #expect(entry.outcome == "done")
    #expect(entry.milliseconds == 1_234)
  }

  @Test("a command a press abandoned is logged as abandoned, with the steps that ran before it stopped")
  func abandoned() {
    let entry = DictationLog.makeCommandEntry(
      .init(
        command: "open slack and search for budget",
        context: screen,
        steps: [.openApp("Slack"), .type("budget")],
        outcome: nil,
        failure: nil,
        duration: .milliseconds(700),
        ran: [StepRecord(step: "open_app Slack", how: "already running", milliseconds: 40, error: nil)]
      ),
      now: Date()
    )
    #expect(entry.outcome == "abandoned")
    #expect(entry.errorKind == nil)
    #expect(entry.ran.map(\.step) == ["open_app Slack"])
  }

  @Test("a failure is written to the command log and to the error log, beside the dictations' failures")
  func failureWritesBoth() throws {
    try withLogPair { commands, errors in
      DictationLog.appendCommand(
        .init(
          command: "open figma",
          context: screen,
          steps: [.openApp("Figma")],
          outcome: .error(message: "No app named Figma is installed."),
          failure: ("VoiceCommandError.appNotFound", "No app named Figma is installed."),
          duration: .milliseconds(900)
        ),
        store: developerModeSwitch(enabled: true),
        to: commands,
        errorsTo: errors
      )
      DictationLog.queue.sync {
        // Nothing to run: the empty sync just waits out the writes already queued.
      }
      let command = try JSONSerialization.jsonObject(with: Data(contentsOf: commands)) as? [String: Any]
      #expect(command?["outcome"] as? String == "failed")
      #expect(command?["errorKind"] as? String == "VoiceCommandError.appNotFound")
      #expect(command?["steps"] as? [String] == ["open_app Figma"])
      let error = try JSONSerialization.jsonObject(with: Data(contentsOf: errors)) as? [String: Any]
      #expect(error?["kind"] as? String == "command.VoiceCommandError.appNotFound")
      #expect(error?["error"] as? String == "No app named Figma is installed.")
      #expect(error?["app"] as? String == "Mail")
    }
  }

  @Test("with developer mode off nothing is written; a command that worked adds nothing to the error log")
  func gated() throws {
    try withLogPair { commands, errors in
      let mute = DictationLog.CommandRecord(
        command: "mute", context: screen, steps: [.media(.mute)], outcome: .done, failure: nil, duration: .zero
      )
      DictationLog.appendCommand(
        mute, store: SettingSwitch(.developerMode, defaults: freshDefaults()), to: commands, errorsTo: errors
      )
      DictationLog.queue.sync {
        // Nothing to run: the empty sync just waits out the writes already queued.
      }
      #expect(!FileManager.default.fileExists(atPath: commands.path(percentEncoded: false)))

      DictationLog.appendCommand(
        mute, store: developerModeSwitch(enabled: true), to: commands, errorsTo: errors
      )
      DictationLog.queue.sync {
        // Nothing to run: the empty sync just waits out the writes already queued.
      }
      #expect(FileManager.default.fileExists(atPath: commands.path(percentEncoded: false)))
      #expect(!FileManager.default.fileExists(atPath: errors.path(percentEncoded: false)))
    }
  }

  @Test("the reset sweep removes the command log with the other two")
  func reset() throws {
    try withTemporaryDirectory(named: "BlurtLogTests") { directory in
      let urls = ["dictations", "errors", "commands"].map { directory.appendingPathComponent("\($0).jsonl") }
      for url in urls { FileManager.default.createFile(atPath: url.path(percentEncoded: false), contents: Data()) }
      #expect(DictationLog.removeStoredLogs(dictations: urls[0], errors: urls[1], commands: urls[2]))
      #expect(urls.allSatisfy { !FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) })
    }
    #expect(DictationLog.defaultCommandURL.lastPathComponent == "commands.jsonl")
  }

  #if os(macOS)
    @Test("a network failure is named by its code")
    func networkFailureName() {
      #expect(VoiceCommandRun.logName(of: URLError(.timedOut)) == "URLError(-1001)")
    }
  #endif

  @Test("an entry carries what the model saw and answered, and how each step ran")
  func entryTrace() {
    let record = DictationLog.CommandRecord(
      command: "reply",
      context: screen,
      steps: [.pressElement(4)],
      outcome: .done,
      failure: nil,
      duration: .milliseconds(10),
      id: "abc",
      ran: [StepRecord(step: "press #4 (button \"Reply\")", how: "AXPress", milliseconds: 260, error: nil)],
      trace: .init(prompt: "<window>…</window>", replies: ["{}", "{\"steps\":[]}"], model: "m", promptVersion: "v1")
    )
    let entry = DictationLog.makeCommandEntry(record, now: Date(timeIntervalSince1970: 0))
    #expect(entry.id == "abc")
    #expect(entry.ran.first?.how == "AXPress")
    #expect(entry.prompt == "<window>…</window>")
    #expect(entry.replies.count == 2)
    #expect(entry.promptVersion == "v1")
  }

  @Test("a complaint is logged against the command it's about, and as a reported failure")
  func feedback() throws {
    let last = DictationLog.CommandRecord(
      command: "go to github.com",
      context: screen,
      steps: [],
      outcome: .done,
      failure: nil,
      duration: .zero,
      id: "cmd-1"
    )
    try withLogPair { commands, errors in
      DictationLog.appendFeedback(
        "that didn't work",
        about: last,
        store: developerModeSwitch(enabled: true),
        to: commands,
        errorsTo: errors
      )
      DictationLog.queue.sync {
        // Nothing to run: the empty sync just waits out the writes already queued.
      }
      let entry = try JSONSerialization.jsonObject(with: Data(contentsOf: commands)) as? [String: Any]
      #expect(entry?["feedback"] as? String == "that didn't work")
      #expect(entry?["about"] as? String == "cmd-1")
      #expect(entry?["aboutCommand"] as? String == "go to github.com")
      let error = try JSONSerialization.jsonObject(with: Data(contentsOf: errors)) as? [String: Any]
      #expect(error?["kind"] as? String == "command.userReported")
    }
  }

  @Test("a short complaint is feedback; a command that only mentions it isn't")
  func complaints() {
    for said in [
      "That last command didn't work.", "that didn’t work", "That's wrong", "it failed", "not what I wanted",
      "Nothing works.", "Nothing happened.", "That didn't do anything.",
      // Ten words is still short; the eleven-word one below is a command.
      "Sorry, I think that last command you ran didn't work.",
    ] {
      #expect(CommandFeedback.isComplaint(said), "\(said)")
    }
    for said in [
      "open Slack", "type the wrong answer is four and send it to the team before the meeting starts",
      "undo that", "work on the report", "Sorry, I think that last command you just ran didn't work.",
    ] {
      #expect(!CommandFeedback.isComplaint(said), "\(said)")
    }
  }
}
