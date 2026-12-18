import Foundation

@testable import AssemblyAI
@testable import BlurtAssemblyAI
@testable import BlurtEngine

/// Scaffolding shared by the transcriber suites, in `Stubs/` for the same reason
/// `makeSession` is: it was copied between two suites. The transcriber reads no
/// setting of its own — the rewrite arrives with each request — so nothing here
/// can reach the process's real `UserDefaults`.
func makeTranscriber(
  apiKey: String?,
  // 500, not 200: the default is for the cases that must never reach the wire
  // (a missing key throws first), so a test that accidentally does reach it
  // fails rather than quietly succeeding on an empty body.
  transport: any HTTPTransport = FakeHTTPTransport { _ in (500, Data()) }
) -> AssemblyAITranscriber {
  AssemblyAITranscriber(apiKeyProvider: { apiKey }, transport: transport)
}

/// Drains a canned frame feed the way a conforming transcriber must: consume it
/// to end-of-audio, then give up if the dictation was abandoned meanwhile.
///
/// The abandonment half is one line now (`TranscriberProtocol` states the rule;
/// cancellation is the whole of it since the context became a value), and that
/// is exactly why it belongs here: the deleted `firstOrAbandoned()` existed
/// because three doubles re-derived the rule in prose and two got it wrong, and
/// three of them had started re-deriving it again.
func drainUntilAbandoned(_ frames: AsyncStream<Data>) async throws {
  for await _ in frames {
    // Drained to the end; the frames themselves don't matter.
  }
  try Task.checkCancellation()
}

/// Drives one chunked dictation request off a canned frame feed — the stand-in
/// for a live capture, which is what `transcribe` takes — and answers the text
/// it would paste. `rewrite` is the press's reading of the settings: Fast with
/// enhanced transcripts on unless a test says otherwise.
func collectTranscript(
  _ transcriber: any TranscriberProtocol,
  pcm: Data = StubPCM.aboveMinimum,
  context: TranscriptionContext? = nil,
  rewrite: RewriteMode? = .fast
) async throws -> String {
  let transcript = try await transcriber.transcribe(
    frames: .oneShot(pcm),
    sampleRate: 16_000,
    context: context,
    rewrite: rewrite
  )
  return transcript.text
}

extension AssemblyAITranscriber {
  /// The SDK client's over-cap copy guard, so a suite can trip it with a few bytes.
  var bufferedAudioByteCap: Int {
    get { client.bufferedAudioByteCap }
    set { client.bufferedAudioByteCap = newValue }
  }

  /// `makeConfig`, as the JSON the request's `config` part carries: what the
  /// wire suites assert on, key by key.
  func makeConfigData(
    sampleRate: Int,
    sttPrompt: String,
    keytermsPrompt: [String],
    customStyle: String?,
    rewrite: RewriteMode?,
    script: OutputScript = .native
  ) throws -> Data {
    try JSONEncoder().encode(
      makeConfig(
        sampleRate: sampleRate,
        sttPrompt: sttPrompt,
        keytermsPrompt: keytermsPrompt,
        context: TranscriptionContext(
          appName: nil, priorText: nil, styleInstructions: customStyle, outputScript: script
        ),
        mode: rewrite ?? .fast
      )
    )
  }
}
