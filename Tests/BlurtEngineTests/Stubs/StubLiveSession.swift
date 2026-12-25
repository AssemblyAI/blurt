import Foundation
import Synchronization

@testable import BlurtEngine

/// A live transcription session a test drives: `say(_:)` delivers a turn,
/// `fail()` ends the turns with an error, and `finish()` — as the model calls
/// it on Stop — ends them cleanly. Records what was sent and how it ended.
final class StubLiveSession: LiveTranscribing {
  private struct State {
    var sent: [Data] = []
    var events: [String] = []
    var started = false
    var finished = false
    var cancelled = false
    var startGate: AsyncGate?
    var finishGate: AsyncGate?
  }

  let turns: AsyncThrowingStream<LiveTurn, any Error>
  private let continuation: AsyncThrowingStream<LiveTurn, any Error>.Continuation
  private let state = Mutex(State())

  var sent: [Data] { state.withLock(\.sent) }
  var events: [String] { state.withLock(\.events) }
  var started: Bool { state.withLock(\.started) }
  var finished: Bool { state.withLock(\.finished) }
  var cancelled: Bool { state.withLock(\.cancelled) }

  init() {
    (turns, continuation) = AsyncThrowingStream.makeStream(of: LiveTurn.self)
  }

  func holdStart(on gate: AsyncGate) { state.withLock { $0.startGate = gate } }
  func holdFinish(on gate: AsyncGate) { state.withLock { $0.finishGate = gate } }

  /// Delivers turn `order`, final unless `isFinal` says otherwise.
  func say(_ text: String, order: Int, isFinal: Bool = true, speaker: String? = nil) {
    continuation.yield(LiveTurn(order: order, transcript: text, isFinal: isFinal, speaker: speaker))
  }

  /// The socket fails mid-recording.
  func fail() {
    continuation.finish(throwing: URLError(.networkConnectionLost))
  }

  func start() async {
    let gate = state.withLock(\.startGate)
    if let gate { await gate.wait() }
    state.withLock { current in
      current.started = true
      current.events.append("start")
    }
  }

  func send(_ pcm: Data) { state.withLock { $0.sent.append(pcm) } }

  func finish() async {
    let gate = state.withLock(\.finishGate)
    if let gate { await gate.wait() }
    state.withLock { current in
      current.finished = true
      current.events.append("finish")
    }
    continuation.finish()
  }

  func cancel() {
    state.withLock { current in
      current.cancelled = true
      current.events.append("cancel")
    }
    continuation.finish()
  }
}
