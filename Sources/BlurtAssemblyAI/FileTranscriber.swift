public import AssemblyAI
public import BlurtEngine
public import Foundation

/// Transcribes a recording — a file dropped on the main window, picked with
/// Browse…, or recorded there — through AssemblyAI's async API, so it can be
/// any length. Blurt's policy over `AsyncTranscriptionClient`: whose key, which
/// User-Agent, and how the speaker turns are written out.
///
/// **Not dictation.** Nothing here touches the dictation request, its cleanup
/// instruction or its history: a recording's transcript is a record of what
/// was said, kept in `TranscriptStore`, never request context.
public struct FileTranscriber: Sendable {
  /// AssemblyAI's latest pre-recorded model (`assemblyai-stt-3-7`) with
  /// Universal-2 fallback for languages outside 3.7's 32-language set:
  /// omitting `speech_models` on `/v2/transcript` still routes to
  /// `universal-3-5-pro`.
  static let speechModels = ["assemblyai-stt-3-7", "universal-2"]

  private let client: AsyncTranscriptionClient
  private let apiKeyProvider: APIKeyProvider

  @preconcurrency
  public init(apiKeyProvider: @escaping APIKeyProvider = { APIKeyStore.current }) {
    self.init(client: Self.client(), apiKeyProvider: apiKeyProvider)
  }

  @preconcurrency
  public init(client: AsyncTranscriptionClient, apiKeyProvider: @escaping APIKeyProvider) {
    self.client = client
    self.apiKeyProvider = apiKeyProvider
  }

  /// Blurt's async client: selects Blurt's pre-recorded models and User-Agent.
  static func client(
    transport: any HTTPTransport = URLSession.shared,
    pollInterval: Duration = AsyncTranscriptionClient.pollInterval
  ) -> AsyncTranscriptionClient {
    AsyncTranscriptionClient(
      transport: transport,
      userAgent: UserAgent.current,
      pollInterval: pollInterval,
      speechModels: speechModels
    )
  }

  /// The transcript as shown and as the transforms read it: one paragraph per
  /// turn, `Speaker A: …`, when more than one person spoke
  /// (`SpeakerTurn.isMultiSpeaker`), else the plain text.
  static func text(of transcript: AsyncTranscript) -> String {
    guard SpeakerTurn.isMultiSpeaker(transcript.utterances.map(\.speaker)) else {
      return transcript.text ?? ""
    }
    return SpeakerTurn.labelled(merging(transcript.utterances))
  }

  /// The utterances as turns, consecutive same-speaker ones merged into one
  /// paragraph — the shape `LiveTranscript` writes for the same run of speech,
  /// so a transcript reads the same whether it was recorded live or uploaded
  /// as a file. The API cuts an utterance at every pause, so one speaker's
  /// unbroken turn otherwise lands as a run of one-line paragraphs the live
  /// path never produces.
  static func merging(_ utterances: [AsyncTranscript.Utterance]) -> [SpeakerTurn] {
    var turns: [SpeakerTurn] = []
    for utterance in utterances {
      if let last = turns.last, last.speaker == utterance.speaker {
        turns[turns.count - 1] = SpeakerTurn(speaker: last.speaker, text: last.text + " " + utterance.text)
      } else {
        turns.append(SpeakerTurn(speaker: utterance.speaker, text: utterance.text))
      }
    }
    return turns
  }

  /// The transcript of the file at `url`. `onPhase` hears the upload's
  /// progress, then transcription as it starts.
  @preconcurrency
  public func transcribe(
    fileAt url: URL,
    onPhase: @escaping @Sendable (AsyncTranscriptionClient.Phase) -> Void = { _ in
      // No phase reporting unless asked.
    }
  ) async throws -> FileTranscription {
    let apiKey = try APIKeyRequirement.key(from: apiKeyProvider)
    let transcript = try await client.transcribe(fileAt: url, apiKey: apiKey, onPhase: onPhase)
    return FileTranscription(text: Self.text(of: transcript), plainText: transcript.text ?? "")
  }
}

extension FileTranscriber: FileTranscribing {
  /// The engine's seam: the same transcription, its phases handed on as the
  /// engine's own.
  @preconcurrency
  public func transcribe(
    fileAt url: URL,
    onPhase: @escaping @Sendable (FileTranscriptionPhase) -> Void
  ) async throws -> FileTranscription {
    try await transcribe(fileAt: url) { (phase: AsyncTranscriptionClient.Phase) in
      switch phase {
      case .uploading(let fractionSent):
        onPhase(.uploading(fractionSent: fractionSent))

      case .transcribing:
        onPhase(.transcribing)
      }
    }
  }
}
