import BlurtAssemblyAI
import BlurtEngine

extension TranscriptsModel {
  /// The model as the app runs it: the saved key, AssemblyAI's async and
  /// realtime APIs and LLM Gateway, the user's history and Recordings folder,
  /// the microphone and system audio, and AVFoundation playback.
  static func production() -> TranscriptsModel {
    let apiKey: @Sendable () -> String? = { APIKeyStore.current }
    return TranscriptsModel(
      apiKey: apiKey,
      transcriber: FileTranscriber(apiKeyProvider: apiKey),
      llm: TranscriptLLM(apiKeyProvider: apiKey),
      store: TranscriptStore(),
      recorder: SystemAudioRecorder(),
      liveSession: { key in AssemblyAILiveTranscription.blurt(apiKey: key) },
      recordingsDirectory: TranscriptStore.recordingsDirectory,
      player: ClipPlayer(),
      reader: TextReader(services: .assemblyAI())
    )
  }
}
