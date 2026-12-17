import AssemblyAI
import Foundation
import Testing

@testable import BlurtAssemblyAI
@testable import BlurtEngine

/// The rewrite mode's decode rule, store round-trip, and what each mode puts on
/// the wire as `rewrite_mode`.
@Suite("RewriteMode")
struct RewriteModeTests {
  @Test("defaults to smart when unset")
  func defaultsToSmart() {
    // An install that never touched the picker gets the larger rewrite model;
    // one that explicitly chose Fast keeps it (see `roundTrips`).
    #expect(RewriteModeStore(defaults: freshDefaults()).mode == .smart)
    #expect(RewriteMode.fromPersisted("") == .smart)
  }

  @Test("persists and reads back a chosen mode")
  func roundTrips() {
    let defaults = freshDefaults()
    RewriteModeStore(defaults: defaults).mode = .smart
    #expect(RewriteModeStore(defaults: defaults).mode == .smart)
    RewriteModeStore(defaults: defaults).mode = .fast
    #expect(RewriteModeStore(defaults: defaults).mode == .fast)
  }

  @Test("disabling enhancement hides the mode without overwriting the selection")
  func enabledMode() {
    let defaults = freshDefaults()
    let store = RewriteModeStore(defaults: defaults)
    #expect(store.enabledMode == .smart)
    store.mode = .fast
    let key = SettingSwitch.Kind.enhancedTranscripts.defaultsKey
    defaults.set(false, forKey: key)
    #expect(store.enabledMode == nil)
    defaults.set(true, forKey: key)
    #expect(store.enabledMode == .fast)
  }

  @Test("an unknown stored value falls back to smart")
  func unknownFallsBack() {
    let defaults = freshDefaults()
    defaults.set("Turbo", forKey: RewriteModeStore.defaultsKey)
    #expect(RewriteModeStore(defaults: defaults).mode == .smart)
    // The wire spelling is not the persisted one, so it must not decode either:
    // "fast" is unknown and reads as the default, not as Fast.
    #expect(RewriteMode.fromPersisted("fast") == .smart)
  }

  @Test("every mode names itself distinctly")
  func labelsAreDistinct() {
    #expect(Set(RewriteMode.allCases.map(\.label)).count == RewriteMode.allCases.count)
    #expect(!RewriteMode.guidance.isEmpty)
  }

  /// The route's default is Smart, so Fast must be asked for by name: an omitted
  /// key runs the slower model.
  @Test("fast sends rewrite_mode as \"fast\"")
  func fastSendsTheKey() throws {
    let object = try config(mode: .fast)
    #expect(object["rewrite_mode"] as? String == "fast")
    #expect(object.keys.sorted() == ["channels", "llm_instruction", "rewrite_mode", "sample_rate"])
  }

  @Test("smart sends rewrite_mode as \"smart\"")
  func smartSendsTheKey() throws {
    #expect(try config(mode: .smart)["rewrite_mode"] as? String == "smart")
  }

  @Test("fast, not smart, is requested while enhanced transcripts are off")
  func fastRequestedWhenRewriteIsDiscarded() throws {
    // The rewrite is discarded unread with the setting off, so asking for the
    // slower model would only cost latency.
    let object = try config(mode: .smart, enhancedTranscripts: false)
    #expect(object["rewrite_mode"] as? String == "fast")
  }

  @Test("the SDK writes each typed mode as its documented spelling")
  func sdkSpellsEachMode() throws {
    for mode in [DictationRewriteMode.fast, .smart] {
      let data = try JSONEncoder().encode(
        DictationConfig(
          sampleRate: 16_000,
          channels: 1,
          sttPrompt: "",
          keytermsPrompt: [],
          llmInstruction: nil,
          rewriteMode: mode
        )
      )
      let object = try jsonObject(data)
      #expect(object["rewrite_mode"] as? String == mode.rawValue)
    }
    #expect(DictationRewriteMode.smart.rawValue == "smart")
  }

  @Test("the rewrite a request is handed is the one applied and reported back")
  func handedRewriteIsAppliedAndReported() async throws {
    // The transcriber reads no setting: what the press resolved decides the
    // paste, and comes back with the prompt for the developer-mode log.
    let transport = FakeHTTPTransport { _ in (200, Data(#"{"text":"um hello","llm_response":"Hello."}"#.utf8)) }
    let transcriber = makeTranscriber(apiKey: "test-key", transport: transport)
    #expect(try await collectTranscript(transcriber, rewrite: nil) == "um hello")

    let context = TranscriptionContext(appName: nil, priorText: "Hi Sam,", recentTranscripts: ["First one."])
    let report = try await transcriber.transcribe(
      frames: .oneShot(StubPCM.aboveMinimum), sampleRate: 16_000, context: context, rewrite: .smart
    )
    #expect(report == DictationTranscript(text: "Hello.", contextPrompt: "First one.\nHi Sam,", rewrite: .smart))
    #expect(report.contextPrompt == STTPrompt.text(context: context))
  }

  @Test("a press reads both settings once: the chosen mode while enhanced, none while verbatim")
  func pressResolvesTheRewrite() {
    let defaults = freshDefaults()
    RewriteModeStore(defaults: defaults).mode = .fast
    #expect(PressStyle(source: .mainWindow, defaults: defaults).rewrite == .fast)
    defaults.set(false, forKey: SettingSwitch.Kind.enhancedTranscripts.defaultsKey)
    #expect(PressStyle(source: .mainWindow, defaults: defaults).rewrite == nil)
  }

  /// Each mode is sent the instruction tuned on its own model: Smart's, measured on the
  /// Voice Arena public set, scored worse than Fast's own when run on Fast.
  @Test("each mode is sent its own cleanup instruction", arguments: RewriteMode.allCases)
  func instructionFollowsTheMode(mode: RewriteMode) throws {
    let object = try config(mode: mode)
    #expect(object["llm_instruction"] as? String == CleanupInstruction.base(for: mode))
  }

  /// With enhanced transcripts off the request asks for Fast — and Fast's instruction
  /// must go with it, whatever the setting says.
  @Test("with enhanced transcripts off, Fast's instruction is sent even when Smart is chosen")
  func unenhancedSendsTheFastInstruction() throws {
    let object = try config(mode: .smart, enhancedTranscripts: false)
    #expect(object["llm_instruction"] as? String == CleanupInstruction.text)
    #expect(object["rewrite_mode"] as? String == "fast")
  }

  /// The mode a request is handed is the one on the wire: the config reads no
  /// setting of its own, so the instruction and `rewrite_mode` can't disagree.
  @Test("the mode a request was given is the one on the wire")
  func givenModeIsTheOneSent() throws {
    let data = try makeTranscriber(apiKey: "test-key")
      .makeConfigData(sampleRate: 16_000, sttPrompt: "", keytermsPrompt: [], customStyle: nil, rewrite: .smart)
    let object = try jsonObject(data)
    #expect(object["rewrite_mode"] as? String == DictationRewriteMode.smart.rawValue)
    #expect(object["llm_instruction"] as? String == CleanupInstruction.base(for: .smart))
  }

  // MARK: - helpers

  private func config(mode: RewriteMode, enhancedTranscripts: Bool = true) throws -> [String: Any] {
    let rewrite = enhancedTranscripts ? mode : nil
    let data = try makeTranscriber(apiKey: "test-key")
      .makeConfigData(sampleRate: 16_000, sttPrompt: "", keytermsPrompt: [], customStyle: nil, rewrite: rewrite)
    return try jsonObject(data)
  }
}
