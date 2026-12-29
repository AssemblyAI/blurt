import Testing

@testable import BlurtEngine

@Suite("Stream broadcaster")
struct StreamBroadcasterTests {
  private func received(after values: [String], by broadcaster: StreamBroadcaster<String>) async -> [String] {
    var broadcaster = broadcaster
    let stream = broadcaster.subscribe(alreadyShowing: nil) { _ in
      // Nothing to remove: the broadcaster ends with the test.
    }
    for value in values { broadcaster.publish(value) }
    broadcaster.finishAll()
    return await stream.reduce(into: []) { $0.append($1) }
  }

  @Test("a repeated value is sent again unless the broadcaster drops repeats")
  func repeats() async {
    let all = await received(after: ["a", "a", "b"], by: StreamBroadcaster(initial: ""))
    #expect(all == ["", "a", "a", "b"])
    let changes = await received(after: ["a", "a", "b"], by: StreamBroadcaster(initial: "", deduplicate: true))
    #expect(changes == ["", "a", "b"])
  }

  @Test("a subscriber already showing the current value isn't sent it again, and counts until it is removed")
  func subscribers() async {
    var broadcaster = StreamBroadcaster(initial: "a")
    #expect(!broadcaster.hasSubscribers)
    let (ended, continuation) = AsyncStream.makeStream(of: Int.self)
    let stream = broadcaster.subscribe(alreadyShowing: "a") { continuation.yield($0) }
    #expect(broadcaster.hasSubscribers)
    broadcaster.publish("b")
    broadcaster.finishAll()
    #expect(await stream.reduce(into: []) { $0.append($1) } == ["b"])

    var ids = ended.makeAsyncIterator()
    if let id = await ids.next() { broadcaster.remove(id) }
    #expect(!broadcaster.hasSubscribers)
  }
}
