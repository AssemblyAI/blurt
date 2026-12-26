import Foundation
import Synchronization
import Testing

@testable import BlurtAssemblyAI
@testable import BlurtEngine

/// Read-aloud clips: the WAV a read's audio is kept in, and the speaker
/// reporting each finished read with it.
@Suite("Read clips")
struct ReadClipTests {
  @Test("the WAV header carries the sizes once finished")
  func wavWriter() throws {
    try withTemporaryDirectory(named: "ReadClipTests") { folder in
      let writer = try WAVWriter(url: folder.appending(path: "clips/clip.wav"), sampleRate: 24_000)
      writer.append(Data(repeating: 1, count: 100))
      writer.append(Data(repeating: 2, count: 60))
      #expect(writer.finish() == 160)
      #expect(writer.finish() == 160)  // idempotent
      writer.append(Data(count: 10))  // after finish: ignored
      let data = try Data(contentsOf: writer.url)
      #expect(data.count == 44 + 160)
      #expect(data.prefix(4) == Data("RIFF".utf8))
      #expect(data[24..<28] == Data([0xC0, 0x5D, 0, 0]))  // 24,000 Hz, little-endian
      #expect(data[28..<32] == Data([0x80, 0xBB, 0, 0]))  // 48,000 bytes per second
      #expect(data[34..<36] == Data([16, 0]))  // bits per sample
      #expect(data[40..<44] == Data([160, 0, 0, 0]))  // audio byte count after finish
      #expect(data == WAVWriter.header(sampleRate: 24_000, dataBytes: 160) + data.dropFirst(44))
    }
  }

  @Test("a failed audio write invalidates the clip, including a second finish")
  func failedAppend() throws {
    try withTemporaryDirectory(named: "ReadClipFailure") { folder in
      let url = folder.appending(path: "clip.wav")
      let writer = try WAVWriter(url: url, sampleRate: 1_000) { try FileHandle(forReadingFrom: $0) }
      writer.append(Data(count: 100))
      #expect(writer.finish() == 0)
      #expect(writer.finish() == 0)
      #expect(try Data(contentsOf: url).count == 44)
    }
  }

  @Test("a stopped read's clip ends where the listening did, and takes nothing after")
  func stopTrimsUnplayedAudio() throws {
    try withTemporaryDirectory(named: "ReadClipTests") { folder in
      // 1,000 samples a second: 2,000 bytes. Half a second was still queued.
      let writer = try WAVWriter(url: folder.appending(path: "clip.wav"), sampleRate: 1_000)
      let sink = ClipRecordingSink(base: QueuedSink(unplayed: 0.5), writer: writer)
      sink.enqueue(Data(repeating: 1, count: 1_000))
      sink.enqueue(Data(repeating: 2, count: 1_000))
      sink.stop()
      sink.stop()  // idempotent: trims once
      sink.enqueue(Data(repeating: 3, count: 1_000))  // the stream's tail, after the stop
      #expect(writer.finish() == 1_000)
      #expect(try Data(contentsOf: writer.url).count == 44 + 1_000)
    }
  }

  @Test("a read stopped before any of it played leaves an empty clip")
  func stopBeforeAnythingPlayed() throws {
    try withTemporaryDirectory(named: "ReadClipTests") { folder in
      let writer = try WAVWriter(url: folder.appending(path: "clip.wav"), sampleRate: 1_000)
      let sink = ClipRecordingSink(base: QueuedSink(unplayed: 5), writer: writer)
      sink.enqueue(Data(repeating: 1, count: 600))
      sink.stop()
      #expect(writer.finish() == 0)
    }
  }

  @Test(
    "An invalid or sub-sample trim seals the clip without dropping audio",
    arguments: [Double.infinity, .nan, -1, 0, 0.0009])
  func sealWithoutTrimming(seconds: Double) throws {
    try withTemporaryDirectory(named: "ReadClipTests") { folder in
      let writer = try WAVWriter(url: folder.appending(path: "clip.wav"), sampleRate: 1_000)
      let pcm = Data([1, 2, 3, 4])
      writer.append(pcm)
      writer.seal(droppingLastSeconds: seconds)
      writer.append(Data([5, 6]))
      #expect(writer.finish() == pcm.count)
      #expect(try Data(contentsOf: writer.url).dropFirst(44) == pcm)
    }
  }

  @Test("the WAV header clamps data sizes above the RIFF 32-bit ceiling without overflowing")
  func headerClampsOversizedDataBytes() {
    let header = WAVWriter.header(sampleRate: 24_000, dataBytes: Int(UInt32.max))
    #expect(header[4..<8] == Data([0xFF, 0xFF, 0xFF, 0xFF]))
    #expect(header[40..<44] == Data([0xDB, 0xFF, 0xFF, 0xFF]))
  }

  @Test("sealing at the clip's exact duration drops every sample even when floating-point multiplication rounds down")
  func sealAtExactClipDurationDropsAllSamples() throws {
    try withTemporaryDirectory(named: "ReadClipTests") { folder in
      let writer = try WAVWriter(url: folder.appending(path: "clip.wav"), sampleRate: 24_000)
      writer.append(Data(repeating: 1, count: 27 * 2))
      // Double(27) / 24_000 * 24_000 rounds to 26.999999999999996; exact-duration seal still drops all 27 samples.
      writer.seal(droppingLastSeconds: Double(27) / 24_000)
      #expect(writer.finish() == 0)
    }
  }

  @Test("a clip never overwrites another's file")
  func noOverwrite() throws {
    try withTemporaryDirectory(named: "ReadClipTests") { folder in
      let url = folder.appending(path: "clip.wav")
      let first = try WAVWriter(url: url, sampleRate: 24_000)
      first.append(Data(repeating: 7, count: 10))
      first.finish()
      #expect(throws: (any Error).self) { try WAVWriter(url: url, sampleRate: 24_000) }
      #expect(try Data(contentsOf: url).count == 44 + 10)
    }
  }

  @Test("a read is reported as a clip holding what played")
  func speakerReportsClip() async throws {
    try await withTemporaryDirectory(named: "ReadClipTests") { folder in
      let clips = Mutex<[ReadClip]>([])
      let speaker = makeSpeaker(in: folder) { clip in clips.withLock { $0.append(clip) } }
      try await speaker.speak(
        "Read this.", style: ReadAloudStyle(rate: 1, skipsJargon: false), onLevel: nil
      )
      let clip = try #require(clips.withLock { $0.first })
      #expect(clip.text == "Read this.")
      #expect(clip.request == nil)
      let audio = try Data(contentsOf: clip.audioURL)
      #expect(audio.count > 44)
      #expect(audio.prefix(4) == Data("RIFF".utf8))
    }
  }

  @Test("a read that produced no audio leaves no clip and no file")
  func emptyReadLeavesNothing() async throws {
    try await withTemporaryDirectory(named: "ReadClipTests") { folder in
      let clips = Mutex(0)
      let speaker = makeSpeaker(in: folder, transport: FakeSpeechTransport(failing: URLError(.timedOut))) { _ in
        clips.withLock { $0 += 1 }
      }
      _ = try? await speaker.speak(
        "Read this.", style: ReadAloudStyle(rate: 1, skipsJargon: false), onLevel: nil
      )
      #expect(clips.withLock { $0 } == 0)
      // Outside `#expect`: a `try` inside a macro doesn't make the closure throwing.
      let left = try FileManager.default.contentsOfDirectory(atPath: folder.path)
      #expect(left.isEmpty)
    }
  }

  @Test("a voice preview plays without writing a clip or saving a Library entry")
  func previewLeavesNoClip() async throws {
    try await withTemporaryDirectory(named: "ReadClipPreviewTests") { folder in
      let clips = Mutex(0)
      let speaker = makeSpeaker(in: folder) { _ in clips.withLock { $0 += 1 } }
      try await speaker.preview(
        "Hi, I'm Default. This is how Blurt reads your selection.",
        style: ReadAloudStyle(rate: 1, skipsJargon: false)
      )
      #expect(clips.withLock { $0 } == 0)
      let left = try FileManager.default.contentsOfDirectory(atPath: folder.path)
      #expect(left.isEmpty)
    }
  }

  @Test("a model's title is cleaned of quotes, a Title: lead and a full stop")
  func cleanTitle() {
    #expect(TranscriptLLM.cleanTitle("\"Quarterly Pipeline Review.\"") == "Quarterly Pipeline Review")
    #expect(TranscriptLLM.cleanTitle("Title: Hiring Plan for Q3\nExtra line") == "Hiring Plan for Q3")
    #expect(TranscriptLLM.cleanTitle("  \"\"  ") == nil)
  }

  @Test("a Title: lead wrapped in markdown or quotes is still dropped")
  func cleanTitleDecoratedLead() {
    #expect(TranscriptLLM.cleanTitle("**Title:** Hiring Plan") == "Hiring Plan")
    #expect(TranscriptLLM.cleanTitle("\"Title: Hiring Plan\"") == "Hiring Plan")
    #expect(TranscriptLLM.cleanTitle("## Title: Hiring Plan.") == "Hiring Plan")
  }

  @Test("a recording's LLM title replaces its file name; a read clip is titled by its text")
  func titles() {
    var recording = SavedTranscript(
      kind: .recording, date: .now, text: "…", fileURL: URL(filePath: "/tmp/Recording.m4a")
    )
    #expect(recording.title == "Recording.m4a")
    recording.generatedTitle = "Pipeline Review"
    #expect(recording.title == "Pipeline Review")
    let read = SavedTranscript(
      kind: .readAloud, date: .now, text: "The selection.", fileURL: URL(filePath: "/tmp/r.wav")
    )
    #expect(read.title == "The selection.")
  }

  private func makeSpeaker(
    in folder: URL,
    transport: FakeSpeechTransport = FakeSpeechTransport(),
    onClip: @escaping @Sendable (ReadClip) -> Void
  ) -> SelectionSpeaker {
    SelectionSpeaker(
      synthesizer: AssemblyAISpeechSynthesizer(apiKeyProvider: { "k" }, transport: transport),
      llm: ReadAloudLLM(apiKeyProvider: { "k" }, transport: FakeHTTPTransport.failing(with: URLError(.timedOut))),
      clips: ReadClipSink(directory: folder, onClip: onClip)
    ) { _ in RecordingSink() }
  }
}
