public import Foundation

/// The live-transcription seam: what a recording streams its audio to and
/// reads its turns from (`TranscriptsModel`). A provider package conforms
/// (`BlurtAssemblyAI`'s `AssemblyAILiveTranscription`, over AssemblyAI's
/// realtime API). `AnyObject`, because a recording tells a stale session from
/// the current one by identity.
public protocol LiveTranscribing: AnyObject, Sendable {
  /// Every turn update as it arrives — a turn's partials, then its final —
  /// until the session ends or fails. Read once per session.
  var turns: AsyncThrowingStream<LiveTurn, any Error> { get }
  /// Opens the session; its turns arrive on `turns`.
  func start() async
  /// Queues recorded PCM (16 kHz mono S16LE) for the session.
  func send(_ pcm: Data) async
  /// Sends what's left and waits for the last turn's final, then closes.
  func finish() async
  /// Closes at once, dropping anything not yet sent.
  func cancel() async
}
