import Foundation
import Synchronization

@testable import BlurtEngine

/// The LLM behind `TranscriptLLM`, offline: a title request gets `title`, any
/// other request `result` — or, while `failing`, an error. Counts the
/// transform requests so a test can tell a cached facet from a fetched one.
final class ScriptedTranscriptChat: ChatCompleting {
  private struct State {
    var failing = false
    var transforms = 0
    var titles = 0
    var transformGate: AsyncGate?
  }

  let title: String
  let result: String
  private let state = Mutex(State())

  var transforms: Int { state.withLock(\.transforms) }
  var titles: Int { state.withLock(\.titles) }

  init(title: String = "Hiring Plan Review", result: String = "Three key points.") {
    self.title = title
    self.result = result
  }

  func setFailing(_ failing: Bool) {
    state.withLock { $0.failing = failing }
  }

  func holdTransforms(on gate: AsyncGate?) {
    state.withLock { $0.transformGate = gate }
  }

  func complete(_ request: ChatRequest, timeout _: TimeInterval) async throws -> ChatReply {
    let isTitle = request.messages.first?.content == TranscriptLLM.titleInstruction
    let (failing, gate) = state.withLock { state in
      if isTitle { state.titles += 1 } else { state.transforms += 1 }
      return (state.failing, isTitle ? nil : state.transformGate)
    }
    if let gate { await gate.wait() }
    if failing { throw URLError(.notConnectedToInternet) }
    return ChatReply(text: isTitle ? title : result, truncated: false)
  }
}
