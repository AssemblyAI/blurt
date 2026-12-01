public import AssemblyAI
public import BlurtEngine
public import Foundation

/// AssemblyAI's live session — the realtime socket, or the UI tests' offline
/// double — as the engine's `LiveTranscribing`: the same calls, with each
/// `RealtimeTurn` handed on as a `LiveTurn`.
public final class AssemblyAILiveTranscription: LiveTranscribing {
  private let session: any LiveTranscriptionSession

  public var turns: AsyncThrowingStream<LiveTurn, any Error> {
    let source = session.turns
    return AsyncThrowingStream { continuation in
      let forward = Task {
        do {
          for try await turn in source { continuation.yield(LiveTurn(turn)) }
          continuation.finish()
        } catch {
          continuation.finish(throwing: error)
        }
      }
      continuation.onTermination = { _ in forward.cancel() }
    }
  }

  public init(_ session: any LiveTranscriptionSession) {
    self.session = session
  }

  /// A Blurt realtime session on `apiKey` (`RealtimeTranscriber.blurt`).
  public static func blurt(apiKey: String) -> AssemblyAILiveTranscription {
    AssemblyAILiveTranscription(RealtimeTranscriber.blurt(apiKey: apiKey))
  }

  public func start() async { await session.start() }

  public func send(_ pcm: Data) async { await session.send(pcm) }

  public func finish() async { await session.finish() }

  public func cancel() async { await session.cancel() }
}
