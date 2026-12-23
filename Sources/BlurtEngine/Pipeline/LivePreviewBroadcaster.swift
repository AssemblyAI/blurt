import Foundation

/// Multi-subscriber fan-out for `DictationSession`'s live preview text.
/// Extracted as a small value type so `DictationSession` stays within its
/// per-type line budget while keeping the same subscription semantics as
/// `phaseStream(alreadyShowing:)`.
struct LivePreviewBroadcaster {
  private(set) var current = ""
  private var continuations: [Int: AsyncStream<String>.Continuation] = [:]
  private var nextID = 0

  var hasSubscribers: Bool { !continuations.isEmpty }

  mutating func subscribe(
    alreadyShowing shown: String?,
    onTermination: @escaping @Sendable (Int) -> Void
  ) -> AsyncStream<String> {
    let (stream, continuation) = AsyncStream.makeStream(of: String.self, bufferingPolicy: .bufferingNewest(1))
    nextID += 1
    let id = nextID
    continuations[id] = continuation
    if current != shown {
      continuation.yield(current)
    }
    continuation.onTermination = { _ in
      onTermination(id)
    }
    return stream
  }

  mutating func remove(_ id: Int) {
    continuations[id] = nil
  }

  mutating func publish(_ text: String) {
    guard text != current else {
      return
    }
    current = text
    for continuation in continuations.values {
      continuation.yield(text)
    }
  }

  mutating func clear() {
    publish("")
  }

  func finishAll() {
    for continuation in continuations.values {
      continuation.finish()
    }
  }
}
