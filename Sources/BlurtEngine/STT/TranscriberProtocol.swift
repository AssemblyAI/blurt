public import Foundation

/// The dictation seam: one utterance in, one final transcript out. The engine
/// names no provider; a provider package conforms (`BlurtAssemblyAI`'s
/// `AssemblyAITranscriber`, over AssemblyAI's dictation API), and a host hands
/// the conformer to `DictationSession`.
public protocol TranscriberProtocol: Sendable {
  /// Transcribe an utterance that is **still being recorded**, uploading the
  /// audio in chunks as the microphone produces it.
  ///
  /// Called at press, not release: the request opens immediately and `frames`
  /// feeds it raw S16LE mono PCM at `sampleRate` (the bytes the capture
  /// delivers, uploaded as-is). Finishing `frames` is what signals
  /// end-of-audio, so the caller ends the stream when recording stops. There is
  /// no buffered variant — a dictation client records in real time, and an
  /// upload that waits for the last sample puts the whole transfer on the path
  /// the user is sitting through. Measured: on a 1 Mbps uplink a 10 s dictation
  /// waits ~3.1 s after speech for a buffered upload versus ~0.5 s chunked.
  /// (A conformer may still finish a recording its streaming route refuses as
  /// too long by other means — `BlurtAssemblyAI`'s `AssemblyAITranscriber` sends
  /// it whole to the buffered route — but it does so behind this same call,
  /// reading `frames` to its end either way, so the caller's contract doesn't
  /// change.)
  ///
  /// `context` supplies the per-utterance priming (focused app + text before the
  /// cursor, the user's recent dictations) as a plain value, resolved *before*
  /// the request opens. It used to be a one-value channel the caller pushed at
  /// release, because the `config` part was written last and could wait on it;
  /// the streaming route puts `config` first, so there is nothing left to wait
  /// with. The caller now owns that wait — see
  /// `DictationSession.startUpload(frames:)`, which bounds it by
  /// `contextWaitBudget` — and hands the settled value in. Pass nil for none.
  ///
  /// Abandonment travels the same simplification: cancelling the task that
  /// called this is the whole of it, because nothing here parks on a channel
  /// that might never deliver.
  ///
  /// A value rather than a closure the request calls back into, so the whole
  /// thing still runs one way: the caller decides the context, then feeds audio,
  /// and the transcriber holds no reference to whatever assembled either.
  ///
  /// A recording that ends below `RecordingLimits.minPCMBytes` may throw
  /// `TranscriberError.audioTooShort`, which the pipeline treats as nothing
  /// said, and a refused credential throws `TranscriberError.credentialRejected`,
  /// which surfaces as the setup blocker `BlurtError.apiKeyRejected`. Every
  /// other failure surfaces as `BlurtError.sttFailed`, except a `BlurtError`
  /// (`.apiKeyMissing`), which surfaces as itself.
  ///
  /// `rewrite` is the press's reading of the rewrite settings
  /// (`PressStyle.rewrite`), resolved once at press: the model the cleanup
  /// rewrite runs on while enhanced transcripts are on, nil while the verbatim
  /// transcript is pasted. A conformer applies it rather than reading the
  /// settings itself, so the request, the paste and the developer-mode log
  /// cannot each see a different setting.
  ///
  /// The utterance resolves to a single final transcript, returned in one
  /// shot (no incremental deltas) — chunking is about the upload, not the
  /// response. It comes back with what the request carried
  /// (`DictationTranscript.contextPrompt`, `.rewrite`), which is what the
  /// developer-mode log records: the conformer knows its provider's field and
  /// limits, and the engine needs neither to rebuild it.
  func transcribe(
    frames: AsyncStream<Data>, sampleRate: Int, context: TranscriptionContext?, rewrite: RewriteMode?
  ) async throws -> DictationTranscript

  // periphery:ignore - called by the iOS keyboard, outside the Mac app's index.
  /// Each preview replaces the entire display draft. Only the return value
  /// may be inserted or saved. Final-only providers can ignore the callback.
  func transcribe(
    frames: AsyncStream<Data>,
    sampleRate: Int,
    context: TranscriptionContext?,
    rewrite: RewriteMode?,
    preview: (@Sendable (String) async -> Void)?
  ) async throws -> DictationTranscript

  /// Optionally pre-open the transcription connection so the next `transcribe`
  /// doesn't pay connection setup (DNS/TCP/TLS) on the latency-sensitive hot
  /// path. Called at record-start, where the handshake overlaps with the user
  /// speaking. Must not throw or block the caller — a failure just means the
  /// real request pays setup as before. A transcriber with nothing to pre-open
  /// does nothing.
  func warmUp() async
}

extension TranscriberProtocol {
  // periphery:ignore - default implementation of the iOS keyboard's preview requirement.
  /// Final-only providers use the ordinary dictation request.
  @preconcurrency
  public func transcribe(
    frames: AsyncStream<Data>,
    sampleRate: Int,
    context: TranscriptionContext?,
    rewrite: RewriteMode?,
    preview _: (@Sendable (String) async -> Void)?
  ) async throws -> DictationTranscript {
    try await transcribe(frames: frames, sampleRate: sampleRate, context: context, rewrite: rewrite)
  }
}
