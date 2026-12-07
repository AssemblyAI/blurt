// mutate-not-target: request plumbing; its mutants sit in a constant-folded limits check.

public import AssemblyAI
public import BlurtEngine
public import Foundation

/// `TranscriberProtocol` backed by AssemblyAI's **dictation** API, through the
/// SDK's `DictationClient` — this type is Blurt's half of each request: whose
/// key, which prompt, which key terms, which cleanup instruction, which rewrite
/// model, and which of the response's two transcripts gets pasted.
///
/// The request carries a JSON `config` part plus the captured audio, and the
/// response body carries both the verbatim transcript and an LLM-rewritten
/// version with disfluencies removed, produced by applying
/// `CleanupInstruction.text` server-side.
///
/// **Every request asks for that rewrite** — `llm_instruction` rides the config
/// unconditionally, and the config carries no on/off switch at all. Which of the
/// two transcripts gets pasted is decided on the *response*, by the "enhanced
/// transcripts" setting (on by default) as the press read it (`PressStyle.rewrite`,
/// handed to `transcribe`): see `transcript(from:enhanced:instruction:)`, which also states
/// what that costs a user who has it off.
///
/// The wire contract — the route, the 120 s cap and its `/v1/transcribe`
/// fallback, and the rule that every request is one the reference describes —
/// is `DictationClient`'s, documented there, and what a recording may be is
/// `DictationLimits`'. The floor this sends with is Blurt's own
/// (`RecordingLimits.minPCMBytes`), checked against the API's by
/// `fitsRecordingLimits`; the `User-Agent` naming Blurt is `UserAgent`'s.
public struct AssemblyAITranscriber: TranscriberProtocol {
  /// Latency instrumentation for the dictation round-trip. Findable via:
  ///   log show --predicate 'subsystem == "dev.alex.blurt" && category == "Transcriber"' --last 1h
  ///
  /// Type-scoped like every other logger in the engine (`MicCapture`,
  /// `DictationLog`, `AudioRouteMonitor`) rather than a module-global, and
  /// handed to the SDK's client so its latency lines land in the same category.
  static let log = HostIdentity.current.logger("Transcriber")
  public static let defaultBaseURL = DictationClient.defaultBaseURL
  /// Whether the engine's recording policy (`RecordingLimits`) fits what the
  /// dictation API accepts (`DictationLimits`): the same sample rate, a cap no
  /// longer than the API's, and a floor no shorter than the one below which it
  /// transcribes nothing. The engine names no provider, so this is where its
  /// numbers meet AssemblyAI's: asserted when a transcriber is built, and pinned
  /// by `RecordingLimitsTests`.
  static let fitsRecordingLimits =
    RecordingLimits.sampleRate == DictationLimits.sampleRate
    && RecordingLimits.maxAudioSeconds <= DictationLimits.maxAudioSeconds
    && RecordingLimits.minAudioSeconds >= DictationLimits.minAudioSeconds
  private let apiKeyProvider: APIKeyProvider
  /// The SDK client every request goes through. Internal and settable so tests
  /// can trip the over-cap fallback's copy guard with a few bytes.
  var client: DictationClient

  /// Reads no setting of its own: whether the rewrite is pasted and which model
  /// runs it arrive with each request (`transcribe`'s `rewrite`, the press's
  /// `PressStyle.rewrite`), and the style appended to the cleanup instruction is
  /// the press's too, carried on the context
  /// (`TranscriptionContext.styleInstructions`) — one profile's text, never a
  /// join of several (see `StyleProfileStore`). So a settings change applies to
  /// the next press without rebuilding the transcriber.
  @preconcurrency
  public init(
    apiKeyProvider: @escaping APIKeyProvider = { APIKeyStore.current },
    baseURL: @escaping @Sendable () -> URL = { Self.defaultBaseURL },
    transport: any HTTPTransport = URLSession.shared
  ) {
    assert(Self.fitsRecordingLimits, "RecordingLimits must fit the dictation API's DictationLimits")
    self.apiKeyProvider = apiKeyProvider
    self.client = DictationClient(
      baseURL: baseURL,
      transport: transport,
      userAgent: UserAgent.current,
      minimumAudioBytes: RecordingLimits.minPCMBytes,
      log: Self.log
    )
  }

  // MARK: - Dictation request

  /// `rewrite` is the press's (`PressStyle.rewrite`): nil pastes the verbatim
  /// transcript, a mode pastes the rewrite that model wrote. It is applied, not
  /// re-read, so the request, the paste and the log follow one reading of the
  /// settings; the result reports it back with the `stt_prompt` the config
  /// carried, which is what the developer-mode log records.
  public func transcribe(
    frames: AsyncStream<Data>,
    sampleRate: Int,
    context: TranscriptionContext?,
    rewrite: RewriteMode?
  ) async throws -> DictationTranscript {
    let apiKey = try APIKeyRequirement.key(from: apiKeyProvider)
    // What goes on the wire is the prior text (recent dictations, then the
    // text before the cursor) and the key terms as keyterms prompting. App name,
    // window title, field label and selected text stay on the machine —
    // `STTPrompt` draws that line, so nothing is filtered here.
    let sttPrompt = STTPrompt.text(context: context)
    let config = makeConfig(
      sampleRate: sampleRate,
      sttPrompt: sttPrompt,
      keytermsPrompt: KeyTerms.fitted(context?.keyTerms ?? []),
      customStyle: context?.styleInstructions,
      // Enhanced transcripts off (`rewrite` nil) asks for Fast: the rewrite is
      // discarded unread, so the slower model would only add latency.
      mode: rewrite ?? .fast,
      script: context?.outputScript ?? .native
    )
    let response: DictationResponse
    do {
      response = try await client.transcribe(frames: frames, config: config, apiKey: apiKey)
    } catch AssemblyAIError.audioTooShort {
      // The engine's one name for "below the floor", which it idles on quietly.
      throw TranscriberError.audioTooShort
    } catch let error as AssemblyAIError where error.isKeyRejected {
      // The engine's one name for a refused key, which it routes to the key as
      // a setup blocker. Named here, not by a wrapper, so every AssemblyAI
      // transcriber does it: a host that dropped `KeyRejectionReporter` would
      // otherwise bring back the red flash with no route to the fix.
      throw TranscriberError.credentialRejected(CredentialFingerprint(apiKey))
    }
    // The paste checks the rewrite against the instruction that was actually sent.
    let text = transcript(from: response, enhanced: rewrite != nil, instruction: config.llmInstruction)
    return DictationTranscript(text: text, contextPrompt: sttPrompt, rewrite: rewrite)
  }

  /// Pre-opens the dictation host's connection (`DictationClient.warmUp()`).
  public func warmUp() async {
    await client.warmUp()
  }

  /// Builds the `config` part sent alongside the audio. Both steering
  /// fields are included only when non-empty: an empty `sttPrompt`
  /// omits `stt_prompt` (no prior text, so the model works from the audio alone
  /// and the service's managed default prompt applies) and an empty
  /// `keytermsPrompt` omits `keyterms_prompt` (which would otherwise ask to boost
  /// nothing). `prompt` is `stt_prompt`'s other name and must never ride
  /// alongside it — see `STTPrompt`. The cleanup instruction is
  /// `cleanupInstruction()`'s and rides every request, whatever the
  /// enhanced-transcripts setting says — that switch is applied to the response,
  /// in `transcript(from:enhanced:instruction:)`. Internal so tests can assert the
  /// config wiring without inspecting the multipart upload body.
  /// Neither steering field is defaulted: every caller states both, so what a
  /// given request does and does not steer with is readable at the call site
  /// rather than inferred from which argument was left off.
  /// `mode` is the model the rewrite runs on (the press's `PressStyle.rewrite`,
  /// or Fast with enhanced transcripts off): it picks the instruction and the
  /// `rewrite_mode`. `script` is the press's `PressStyle.script`, which only the
  /// instruction carries: the route has no field for it. Defaulted (to Native, which
  /// adds nothing) only to keep the signature inside SwiftLint's parameter count;
  /// `transcribe` always passes it.
  func makeConfig(
    sampleRate: Int,
    sttPrompt: String,
    keytermsPrompt: [String],
    customStyle: String?,
    mode: RewriteMode,
    script: OutputScript = .native
  ) -> DictationConfig {
    DictationConfig(
      sampleRate: sampleRate,
      channels: 1,
      sttPrompt: sttPrompt,
      keytermsPrompt: keytermsPrompt,
      llmInstruction: cleanupInstruction(appending: customStyle, script: script, mode: mode),
      // Always explicit: the route's default is Smart, so an omitted key would
      // not mean Fast.
      rewriteMode: mode.wireValue
    )
  }

  /// The cleanup instruction this request asks the route to rewrite with. Returning
  /// nil would leave the wording to the service — which is *not* the same as no
  /// rewrite; see `DictationConfig.llmInstruction` — and is the one-line revert
  /// should the shipped instruction ever need pulling.
  ///
  /// `customStyle` is the press's style (`TranscriptionContext.styleInstructions`);
  /// `script` asks for romanized spelling (`OutputScript.roman`); `mode` picks the
  /// instruction tuned for the model that will apply it.
  private func cleanupInstruction(appending customStyle: String?, script: OutputScript, mode: RewriteMode) -> String? {
    CleanupInstruction.sendable(appending: customStyle, mode: mode, script: script)
  }
}
