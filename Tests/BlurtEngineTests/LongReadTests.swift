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
  /// The voice's sentence cuts, as `AssemblyAISpeechSynthesizer` hands them in.
  private static func sentences(_ text: String, _ maxCharacters: Int) -> [String] {
    SpeechSegmenter.segments(of: text, maxCharacters: maxCharacters)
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
    clock: (any Clock<Duration>)? = nil
  ) -> SelectionSpeaker {
    let voice = AssemblyAISpeechSynthesizer(apiKeyProvider: { "k" }, transport: transport)
    let reader = ReadAloudLLM(apiKeyProvider: { "k" }, transport: gateway)
    if let clock {
      return SelectionSpeaker(synthesizer: voice, llm: reader, clock: clock) { _ in sink }
    }
    return SelectionSpeaker(synthesizer: voice, llm: reader) { _ in sink }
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
    let pieces = ListeningChunks.chunks(of: text, sentences: Self.sentences)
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
    let pieces = ListeningChunks.chunks(of: article(paragraphs: 6), sentences: Self.sentences)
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
    let chunks = ListeningChunks.chunks(of: "Para one.\r\n\r\nPara two.", sentences: Self.sentences)
    #expect(chunks == ["Para one.\n\nPara two."])
  }

  @Test("skip-jargon rewrites a long article a piece at a time, and reading starts after the first")
  func rewritesInPieces() async throws {
    let text = article(paragraphs: 6)
    let pieces = ListeningChunks.chunks(of: text, sentences: Self.sentences)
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
      of: text, maxCharacters: 1_200, firstMaxCharacters: 1_200, sentences: Self.sentences
    )
    #expect(chunks.count > 1)
    #expect(chunks.allSatisfy { $0.count <= 1_200 })
    #expect(
      chunks.joined(separator: " ").split(whereSeparator: \.isWhitespace)
        == text.split(whereSeparator: \.isWhitespace))
    #expect(ListeningChunks.chunks(of: "Short.", sentences: Self.sentences) == ["Short."])
    #expect(ListeningChunks.chunks(of: "  \n\n ", sentences: Self.sentences).isEmpty)
  }

  @Test("stops instead of hanging when queued audio stops draining")
  func stopsWhenBufferStalls() async throws {
    let clock = TestClock()
    let transport = FakeSpeechTransport()
    let sink = RecordingSink()
    sink.bufferedAfterEnqueue = 60
    let text = article(paragraphs: 4)
    let reading = Task {
      try await speaker(transport, sink: sink, clock: clock).speak(text)
    }
    let stallSteps = 5
    for _ in 0..<stallSteps {
      await clock.waitUntilSleeping(for: .seconds(1))
      clock.advance(by: .seconds(1))
    }
    try await reading.value
    #expect(sink.stopped)
    #expect(!sink.drained)
    #expect(transport.spoken.count == 1)
  }

  @Test("resets the stall timeout whenever queued audio keeps draining")
  func resetsStallTimeoutOnProgress() async throws {
    let clock = TestClock()
    let transport = FakeSpeechTransport()
    let sink = RecordingSink()
    sink.bufferedAfterEnqueue = 36
    let text = article(paragraphs: 2)
    let pieces = ListeningChunks.chunks(of: text, sentences: Self.sentences)
    #expect(pieces.count > 1)
    let reading = Task {
      try await speaker(transport, sink: sink, clock: clock).speak(text)
    }
    for remaining in stride(from: 35.0, through: 30.0, by: -1.0) {
      await clock.waitUntilSleeping(for: .seconds(1))
      sink.bufferedAfterEnqueue = nil
      sink.bufferedSeconds = remaining
      clock.advance(by: .seconds(1))
    }
    try await reading.value
    #expect(!sink.stopped)
    #expect(sink.drained)
    #expect(transport.spoken == pieces)
  }
}
