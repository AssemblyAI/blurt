/// Multi-subscriber `AsyncStream` fan-out shared by `DictationSession`'s phase
/// and live-preview streams.
struct StreamBroadcaster<Value: Equatable & Sendable> {
  private(set) var current: Value
  private let bufferingPolicy: AsyncStream<Value>.Continuation.BufferingPolicy
  private let deduplicate: Bool
  private var continuations: [Int: AsyncStream<Value>.Continuation] = [:]
  private var nextID = 0

  var hasSubscribers: Bool { !continuations.isEmpty }

  init(
    initial: Value,
    bufferingPolicy: AsyncStream<Value>.Continuation.BufferingPolicy = .unbounded,
    deduplicate: Bool = false
  ) {
    current = initial
    self.bufferingPolicy = bufferingPolicy
    self.deduplicate = deduplicate
  }

  mutating func subscribe(
    alreadyShowing shown: Value?,
    onTermination: @escaping @Sendable (Int) -> Void
  ) -> AsyncStream<Value> {
    let (stream, continuation) = AsyncStream.makeStream(of: Value.self, bufferingPolicy: bufferingPolicy)
    nextID += 1  // mutate-ok: ids are only compared for equality; counting down is as unique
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

  mutating func publish(_ value: Value) {
    if deduplicate, value == current {
      return
    }
    current = value
    for continuation in continuations.values {
      continuation.yield(value)
    }
  }

  func finishAll() {
    for continuation in continuations.values {
      continuation.finish()
    }
  }
}

extension StreamBroadcaster where Value == String {
  mutating func clear() {
    publish("")
  }
}
