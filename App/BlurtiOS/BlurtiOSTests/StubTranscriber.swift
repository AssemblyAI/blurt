import BlurtEngine
import Foundation

/// A transcriber that answers every utterance with the same words, offline.
nonisolated struct StubTranscriber: TranscriberProtocol {
  let text: String

  func transcribe(
    frames: AsyncStream<Data>, sampleRate _: Int, context _: TranscriptionContext?, rewrite: RewriteMode?
  ) async -> DictationTranscript {
    for await _ in frames {
      // Drained only: the words are fixed, whatever the audio says.
    }
    // No prompt: the stub sends nothing.
    return DictationTranscript(text: text, rewrite: rewrite)
  }

  func warmUp() {
    // No connection to pre-open: the stub never reaches a network.
  }
}
