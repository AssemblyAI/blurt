import Foundation
import Testing

@testable import BlurtAssemblyAI
@testable import BlurtEngine

/// The output-script setting: its decode rule and store round-trip, how a press
/// reads it, and what it adds to the cleanup instruction — nothing at all under
/// the native default.
@Suite("OutputScript", .timeLimit(.minutes(1)))
struct OutputScriptTests {
  @Test("defaults to native when unset or unknown")
  func defaultsToNative() {
    let defaults = freshDefaults()
    #expect(OutputScriptStore(defaults: defaults).script == .native)
    defaults.set("Cyrillic", forKey: OutputScriptStore.defaultsKey)
    #expect(OutputScriptStore(defaults: defaults).script == .native)
    #expect(OutputScript.fromPersisted("") == .native)
  }

  @Test("persists and reads back a chosen script")
  func roundTrips() {
    let defaults = freshDefaults()
    OutputScriptStore(defaults: defaults).script = .roman
    #expect(defaults.string(forKey: OutputScriptStore.defaultsKey) == "Roman")
    #expect(OutputScriptStore(defaults: defaults).script == .roman)
    OutputScriptStore(defaults: defaults).script = .native
    #expect(OutputScriptStore(defaults: defaults).script == .native)
  }

  @Test("every script names itself distinctly")
  func labelsAreDistinct() {
    #expect(Set(OutputScript.allCases.map(\.label)).count == OutputScript.allCases.count)
    #expect(!OutputScript.guidance.isEmpty)
  }

  @Test("a press reads the script while enhanced, and native while verbatim")
  func pressResolvesTheScript() {
    let defaults = freshDefaults()
    #expect(PressStyle(source: .mainWindow, defaults: defaults).script == .native)
    OutputScriptStore(defaults: defaults).script = .roman
    #expect(PressStyle(source: .mainWindow, defaults: defaults).script == .roman)
    defaults.set(false, forKey: SettingSwitch.Kind.enhancedTranscripts.defaultsKey)
    #expect(PressStyle(source: .mainWindow, defaults: defaults).script == .native)
  }

  /// The default must leave every request byte for byte what it was.
  @Test("native adds nothing to the instruction", arguments: RewriteMode.allCases)
  func nativeChangesNothing(mode: RewriteMode) {
    #expect(
      CleanupInstruction.sendable(appending: nil, mode: mode, script: .native) == CleanupInstruction.base(for: mode))
    let style = "always write in lowercase"
    #expect(
      CleanupInstruction.sendable(appending: style, mode: mode, script: .native)
        == CleanupInstruction.sendable(appending: style, mode: mode))
    #expect(CleanupInstruction.rule(for: .native) == nil)
  }

  @Test("roman appends its rule as a preference, after any style", arguments: RewriteMode.allCases)
  func romanAppendsTheRule(mode: RewriteMode) {
    let lead = CleanupInstruction.styled(for: mode) + CleanupInstruction.customStylePreamble
    let rule = CleanupInstruction.romanScriptRule
    #expect(CleanupInstruction.sendable(appending: nil, mode: mode, script: .roman) == lead + rule)
    #expect(CleanupInstruction.sendable(appending: "  ", mode: mode, script: .roman) == lead + rule)
    let styled = CleanupInstruction.sendable(appending: "always write in lowercase", mode: mode, script: .roman)
    #expect(styled == lead + "always write in lowercase\n" + rule)
  }

  /// The longest instruction a request can send, a full style and the rule, stays
  /// far inside the 64 KiB the service allows the whole `config` part.
  @Test("a full style plus the roman rule stays inside the config budget")
  func longestRomanRequestFits() {
    let longest = CleanupInstruction.sendable(
      appending: String(repeating: "x", count: StyleProfileStore.characterLimit), mode: .smart, script: .roman
    )
    #expect(longest.hasSuffix(CleanupInstruction.romanScriptRule))
    #expect(longest.utf8.count < 16 * 1_024)
  }

  @Test("the chosen script reaches llm_instruction and nothing else on the wire")
  func scriptRidesTheInstruction() throws {
    let transcriber = makeTranscriber(apiKey: "test-key")
    let native = try jsonObject(
      transcriber.makeConfigData(
        sampleRate: 16_000, sttPrompt: "", keytermsPrompt: [], customStyle: nil, rewrite: .smart
      )
    )
    let roman = try jsonObject(
      transcriber.makeConfigData(
        sampleRate: 16_000, sttPrompt: "", keytermsPrompt: [], customStyle: nil, rewrite: .smart, script: .roman
      )
    )
    #expect(native["llm_instruction"] as? String == CleanupInstruction.base(for: .smart))
    #expect(
      roman["llm_instruction"] as? String == CleanupInstruction.sendable(appending: nil, mode: .smart, script: .roman))
    #expect(roman.keys.sorted() == native.keys.sorted())
  }

  /// Roman letters alone must keep the press's context: a snapshot with nothing
  /// else in it collapses to nil, which would drop the script with it.
  @Test("a press's script rides its request even with no other context")
  func pressScriptRidesTheRequest() async {
    let roman = PressStyle(instructions: nil, name: nil, rewrite: .smart, script: .roman)
    let fixture = makeSession(mode: .transcript("Hello world.")) { _ in roman }

    await fixture.session.dictate()

    let contexts = await fixture.transcriber.receivedContexts
    #expect(contexts.map { $0?.outputScript } == [.roman])
    #expect(TranscriptionContext(appName: nil, priorText: nil, outputScript: .roman).isEmpty == false)
    #expect(TranscriptionContext(appName: nil, priorText: nil).isEmpty)
  }
}
