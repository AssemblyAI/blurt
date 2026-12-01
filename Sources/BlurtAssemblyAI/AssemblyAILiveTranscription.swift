public import AssemblyAI
public import BlurtEngine
public import Foundation

/// AssemblyAI's live session — the realtime socket, or the UI tests' offline
/// double — as the engine's `LiveTranscribing`: the same calls, with each
/// `RealtimeTurn` handed on as a `LiveTurn`.
public final class AssemblyAILiveTranscription: LiveTranscribing {
  private let session: any LiveTranscriptionSession

  /// The session's turns as the engine's, forwarded once: the SDK's stream
  /// has one consumer, so it is read here, at creation, and never again.
  public let turns: AsyncThrowingStream<LiveTurn, any Error>

  public init(_ session: any LiveTranscriptionSession) {
    self.session = session
    let source = session.turns
    turns = AsyncThrowingStream { continuation in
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

  /// A Blurt realtime session on `apiKey` (`RealtimeTranscriber.blurt`).
  public static func blurt(apiKey: String) -> AssemblyAILiveTranscription {
    AssemblyAILiveTranscription(RealtimeTranscriber.blurt(apiKey: apiKey))
  }

  public func start() async { await session.start() }

  public func send(_ pcm: Data) async { await session.send(pcm) }

  public func finish() async { await session.finish() }

  public func cancel() async { await session.cancel() }
}
