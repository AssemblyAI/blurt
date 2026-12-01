import Foundation
import Synchronization

@testable import BlurtEngine

/// A live transcription session a test drives: `say(_:)` delivers a turn,
/// `fail()` ends the turns with an error, and `finish()` — as the model calls
/// it on Stop — ends them cleanly. Records what was sent and how it ended.
final class StubLiveSession: LiveTranscribing {
  private struct State {
    var sent: [Data] = []
    var started = false
    var finished = false
    var cancelled = false
  }

  let turns: AsyncThrowingStream<LiveTurn, any Error>
  private let continuation: AsyncThrowingStream<LiveTurn, any Error>.Continuation
  private let state = Mutex(State())

  var sent: [Data] { state.withLock(\.sent) }
  var started: Bool { state.withLock(\.started) }
  var finished: Bool { state.withLock(\.finished) }
  var cancelled: Bool { state.withLock(\.cancelled) }

  init() {
    (turns, continuation) = AsyncThrowingStream.makeStream(of: LiveTurn.self)
  }

  /// Delivers turn `order`, final unless `isFinal` says otherwise.
  func say(_ text: String, order: Int, isFinal: Bool = true, speaker: String? = nil) {
    continuation.yield(LiveTurn(order: order, transcript: text, isFinal: isFinal, speaker: speaker))
  }

  /// The socket fails mid-recording.
  func fail() {
    continuation.finish(throwing: URLError(.networkConnectionLost))
  }

  func start() { state.withLock { $0.started = true } }

  func send(_ pcm: Data) { state.withLock { $0.sent.append(pcm) } }

  func finish() {
    state.withLock { $0.finished = true }
    continuation.finish()
  }

  func cancel() {
    state.withLock { $0.cancelled = true }
    continuation.finish()
  }
}
