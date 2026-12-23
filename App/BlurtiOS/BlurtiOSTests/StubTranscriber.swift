import BlurtEngine
import Foundation

/// A transcriber that answers every utterance with the same words, offline.
nonisolated struct StubTranscriber: TranscriberProtocol {
  let text: String
  var draft: String?
  /// Later drafts, shown as the test sends them; `shown` runs once the keyboard has taken each.
  var script: AsyncStream<String>?
  var shown: (@Sendable () async -> Void)?

  func transcribe(
    frames: AsyncStream<Data>,
    sampleRate: Int,
    context: TranscriptionContext?,
    rewrite: RewriteMode?,
    preview: (@Sendable (String) async -> Void)?
  ) async -> DictationTranscript {
    if let draft { await preview?(draft) }
    if let script {
      for await next in script {
        await preview?(next)
        await shown?()
      }
    }
    return await transcribe(frames: frames, sampleRate: sampleRate, context: context, rewrite: rewrite)
  }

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
