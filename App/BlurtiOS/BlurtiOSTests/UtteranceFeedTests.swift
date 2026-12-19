import Foundation
import Testing

@testable import BlurtiOS

@Suite("Utterance feed")
struct UtteranceFeedTests {
  private func pcm(_ samples: [Int16]) -> Data {
    samples.withUnsafeBufferPointer { Data(buffer: $0) }
  }

  @Test("digital silence is all zeros; a quiet room's noise floor is not")
  func digitalSilence() {
    #expect(UtteranceFeed.isDigitalSilence(pcm([0, 0, 0, 0])))
    #expect(!UtteranceFeed.isDigitalSilence(pcm([0, 1, 0, 0])))
    #expect(!UtteranceFeed.isDigitalSilence(pcm([3, -3, 2, -2])))
  }

  @Test("chunks reach the utterance between begin and end, the tally counts them, and nothing outside")
  func tally() async {
    let feed = UtteranceFeed()
    feed.deliver(pcm([1_000, -1_000]))
    #expect(!feed.isCapturing)
    let stream = feed.begin()
    #expect(feed.isCapturing)
    feed.deliver(pcm([1_000, -1_000]))
    feed.deliver(Data())
    feed.deliver(pcm([1_000, -1_000, 1_000]))
    let bytes = feed.end()
    #expect(bytes == 10)
    #expect(!feed.isCapturing)
    var sizes: [Int] = []
    for await chunk in stream { sizes.append(chunk.count) }
    #expect(sizes == [4, 6])
    feed.deliver(pcm([1]))
    #expect(feed.end() == 0)
  }

  @Test("Audio after the utterance leaves the last recorded meter level intact")
  @MainActor
  func lastLevel() async {
    let feed = UtteranceFeed()
    _ = feed.begin()
    feed.deliver(pcm([16_000, -16_000]))
    feed.end()
    feed.deliver(pcm([0, 0]))

    // The meter buffers just the latest value. Bound the read if a regression leaves it empty.
    var level: Float?
    let read = Task {
      var iterator = feed.levels.makeAsyncIterator()
      level = await iterator.next()
    }
    defer { read.cancel() }
    #expect(await until { level != nil })
    #expect((level ?? 0) > 0)
  }
}
