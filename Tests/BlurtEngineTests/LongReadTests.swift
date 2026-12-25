import Foundation
import Synchronization
import Testing

@testable import AssemblyAI
@testable import BlurtAssemblyAI
@testable import BlurtEngine

/// Long articles: reading starts after the first sentence, text goes to the
/// service only as fast as it's listened to, and skip-jargon rewrites one chunk
/// at a time instead of the whole article up front.
@Suite("Long reads", .timeLimit(.minutes(1)))
struct LongReadTests {
  @Test("packing later requests preserves hard cuts within a word")
  func unbrokenSelection() {
    let text = String(repeating: "abcdef", count: 300)
    let pieces = ListeningChunks.chunks(of: text)
    #expect(pieces.map(\.count) == [400, 1_400])
    #expect(pieces.joined() == text)
  }

  /// A read under way (`pacedRead`) and what the test drives it with.
  private struct PacedRead {
    let clock: TestClock
    let transport: FakeSpeechTransport
    let sink: RecordingSink
    let pieces: [String]
    let reading: Task<Void, any Error>
  }

  /// An article of `paragraphs` paragraphs, each a dozen sentences long.
  private func article(paragraphs: Int) -> String {
    (1...paragraphs).map { index in
      (1...12).map { "Paragraph \(index) sentence \($0) runs on a little." }.joined(separator: " ")
    }
    .joined(separator: "\n\n")
  }

  private func speaker(
    _ transport: FakeSpeechTransport,
    sink: RecordingSink,
    gateway: any HTTPTransport = FakeHTTPTransport.failing(
      with: URLError(.notConnectedToInternet)
    ),
    // wall-clock-ok: the speaker's own default; a test that times a stall passes a TestClock
    clock: any Clock<Duration> = SuspendingClock()
  ) -> SelectionSpeaker {
    SelectionSpeaker(
      synthesizer: AssemblyAISpeechSynthesizer(apiKeyProvider: { "k" }, transport: transport),
      llm: ReadAloudLLM(apiKeyProvider: { "k" }, transport: gateway),
      clock: clock
    ) { _ in sink }
  }

  /// Steps `clock` a second at a time, `seconds` times, each once the stall
  /// check's one-second sleep has parked on it.
  private func step(_ clock: TestClock, seconds: Int) async {
    for _ in 0..<seconds {
      await clock.waitUntilSleeping(for: .seconds(1))
      clock.advance(by: .seconds(1))
    }
  }

  @Test("selections up to 100,000 characters are read, so a long article isn't cut off")
  func raisedCap() {
    #expect(SelectionSpeaker.maxCharacters == 100_000)
  }

  @Test("the next piece is asked for only once little audio is queued ahead")
  func pacesByPlayback() async throws {
    let transport = FakeSpeechTransport()
    let sink = RecordingSink()
    let text = article(paragraphs: 4)
    let pieces = ListeningChunks.chunks(of: text)
    #expect(pieces.count > 2)
    // The first piece's audio leaves a minute waiting to be heard.
    sink.bufferedAfterEnqueue = 60
    let reading = Task { try await speaker(transport, sink: sink).speak(text) }
    // The check before the first piece finds room; the one after it finds the
    // minute queued, and is what would send the second piece if pacing were
    // broken. Wait for that check rather than sleeping past it: once it has
    // answered, the next piece can only go out after the queue drains.
    try await waitUntil("the speaker's second room check") { sink.roomChecks >= 2 }
    #expect(transport.spoken == [pieces[0]], "a piece went out while a minute was still queued")
    // The listener catches up.
    sink.bufferedAfterEnqueue = nil
    sink.bufferedSeconds = 0
    try await reading.value
    #expect(transport.spoken == pieces)
  }

  @Test("the first piece is short, so reading starts after a paragraph, not the article")
  func shortFirstPiece() {
    let pieces = ListeningChunks.chunks(of: article(paragraphs: 6))
    #expect(pieces[0].count <= ListeningChunks.firstMaxCharacters)
    #expect(pieces.dropFirst().allSatisfy { $0.count <= ListeningChunks.maxCharacters })
  }

  @Test("paragraphs split on a blank line whatever the line ending")
  func paragraphsAnyLineEnding() {
    let expected = ["Para one.\nStill one.", "Para two."]
    #expect(ListeningChunks.paragraphs(of: "Para one.\nStill one.\n\nPara two.") == expected)
    #expect(ListeningChunks.paragraphs(of: "Para one.\r\nStill one.\r\n\r\nPara two.\r\n") == expected)
    #expect(ListeningChunks.paragraphs(of: "Para one.\rStill one.\r\rPara two.") == expected)
    // Packed back together with a paragraph break, not a space.
    let chunks = ListeningChunks.chunks(of: "Para one.\r\n\r\nPara two.")
    #expect(chunks == ["Para one.\n\nPara two."])
  }

  @Test("skip-jargon rewrites a long article a piece at a time, and reading starts after the first")
  func rewritesInPieces() async throws {
    let text = article(paragraphs: 6)
    let pieces = ListeningChunks.chunks(of: text)
    let gateway = GatedRewrites()
    let transport = FakeSpeechTransport()
    let sink = RecordingSink()
    let reading = Task {
      try await speaker(transport, sink: sink, gateway: gateway)
        .speak(text, style: ReadAloudStyle(rate: 1, skipsJargon: true))
    }
    // Only the first piece's rewrite is answered, and it's already being read.
    gateway.release(1)
    try await waitUntil("the first piece to be spoken") { !transport.spoken.isEmpty }
    for _ in 0..<200 { await Task.yield() }
    #expect(transport.spoken == ["Rewritten 1. The words read aloud."])
    #expect(gateway.asked <= 2, "the whole article went to the gateway before reading")
    gateway.release(.max)
    try await reading.value
    #expect(transport.spoken.count == pieces.count)
    #expect(gateway.asked == pieces.count)
  }

  @Test("pieces break at paragraphs, each within its limit, losing no text")
  func chunks() {
    let paragraph = String(repeating: "Some words in a sentence. ", count: 20)
    let text = Array(repeating: paragraph.trimmingCharacters(in: .whitespaces), count: 5).joined(separator: "\n\n")
    let chunks = ListeningChunks.chunks(
      of: text, maxCharacters: 1_200, firstMaxCharacters: 1_200
    )
    #expect(chunks.count > 1)
    #expect(chunks.allSatisfy { $0.count <= 1_200 })
    #expect(
      chunks.joined(separator: " ").split(whereSeparator: \.isWhitespace)
        == text.split(whereSeparator: \.isWhitespace))
    #expect(ListeningChunks.chunks(of: "Short.") == ["Short."])
    #expect(ListeningChunks.chunks(of: "  \n\n ").isEmpty)
  }

  @Test("a long paragraph breaks at sentence ends and packs the rest into the larger next piece")
  func sentenceBoundaries() {
    let chunks = ListeningChunks.chunks(
      of: "First sentence. Dr. Smith left. We stayed.", maxCharacters: 30, firstMaxCharacters: 20
    )
    #expect(chunks == ["First sentence.", "Dr. Smith left. We stayed."])
  }

  @Test("a paragraph exactly at the limit stays whole, and paragraphs that exactly fit share a piece")
  func chunkLimitIsInclusive() {
    // Splitting this paragraph into segments would replace the newline with a space.
    let whole = ListeningChunks.chunks(
      of: "Abcd\nefgh", maxCharacters: 9, firstMaxCharacters: 9
    )
    #expect(whole == ["Abcd\nefgh"])
    let packed = ListeningChunks.chunks(
      of: "Abcd\n\nefgh", maxCharacters: 10, firstMaxCharacters: 10
    )
    #expect(packed == ["Abcd\n\nefgh"])
    let oneOver = ListeningChunks.chunks(
      of: "Abcd\n\nefgh", maxCharacters: 9, firstMaxCharacters: 9
    )
    #expect(oneOver == ["Abcd", "efgh"])
  }

  @Test("fails instead of hanging when queued audio stops draining")
  func failsWhenBufferStalls() async throws {
    let clock = TestClock()
    let transport = FakeSpeechTransport()
    let sink = RecordingSink()
    sink.bufferedAfterEnqueue = 60
    let text = article(paragraphs: 4)
    let reading = Task {
      try await speaker(transport, sink: sink, clock: clock).speak(text)
    }
    await step(clock, seconds: Int(SelectionSpeaker.bufferStallTimeout / .seconds(1)))
    await #expect(throws: ReadAloudPlaybackError.stalled) { try await reading.value }
    #expect(sink.stopped)
    #expect(!sink.drained)
    #expect(transport.spoken.count == 1)
  }

  @Test("a pause shorter than the stall timeout, like an AirPods handoff, reads on")
  func readsOnAfterShortPause() async throws {
    let read = pacedRead()
    // Output holds for well under the timeout, then drains again.
    await step(read.clock, seconds: Int(SelectionSpeaker.bufferStallTimeout / .seconds(1)) - 5)
    await read.clock.waitUntilSleeping(for: .seconds(1))
    read.sink.bufferedAfterEnqueue = nil
    read.sink.bufferedSeconds = 0
    read.clock.advance(by: .seconds(1))
    try await expectReadToTheEnd(read)
  }

  @Test("resets the stall timeout whenever queued audio keeps draining")
  func resetsStallTimeoutOnProgress() async throws {
    let read = pacedRead()
    #expect(read.pieces.count > 1)
    for remaining in stride(from: 35.0, through: 30.0, by: -1.0) {
      await read.clock.waitUntilSleeping(for: .seconds(1))
      read.sink.bufferedAfterEnqueue = nil
      read.sink.bufferedSeconds = remaining
      read.clock.advance(by: .seconds(1))
    }
    try await expectReadToTheEnd(read)
  }

  /// A two-paragraph article being read on a `TestClock`, its first piece
  /// leaving 36 s queued: six over `bufferTarget`, so the stall check waits.
  private func pacedRead() -> PacedRead {
    let clock = TestClock()
    let transport = FakeSpeechTransport()
    let sink = RecordingSink()
    sink.bufferedAfterEnqueue = 36
    let text = article(paragraphs: 2)
    let reader = speaker(transport, sink: sink, clock: clock)
    // Awaited, with its error, by `expectReadToTheEnd`.
    let reading = Task { try await reader.speak(text) }
    return PacedRead(
      clock: clock,
      transport: transport,
      sink: sink,
      pieces: ListeningChunks.chunks(of: text),
      reading: reading
    )
  }

  /// The read finished whole: every piece spoken, played out, never stopped.
  private func expectReadToTheEnd(_ read: PacedRead) async throws {
    try await read.reading.value
    #expect(!read.sink.stopped)
    #expect(read.sink.drained)
    #expect(read.transport.spoken == read.pieces)
  }
}
