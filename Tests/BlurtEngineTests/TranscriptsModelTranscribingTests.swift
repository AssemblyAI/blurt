#if os(macOS)
  import Foundation
  import Testing

  @testable import BlurtEngine

  /// A file dropped on the main window, end to end on doubles: saved to the
  /// Library first, its progress, and every way its run ends — a transcript,
  /// no speech, a failure seen or unseen, a deletion — plus what a drop that
  /// holds no audio gets.
  @Suite("Transcripts model: file transcription")
  @MainActor
  struct TranscriptsModelTranscribingTests {
    private struct Offline: Error {}

    /// A fixture whose transcriber reports `phases`, holds each run at `gate`,
    /// then answers with `answer` — and a file dropped on it, its entry saved.
    private func dropGated(
      _ gate: AsyncGate,
      phases: [FileTranscriptionPhase] = [],
      answer: @escaping @Sendable (URL) throws -> FileTranscription
    ) throws -> (TranscriptsModelFixture, SavedTranscript) {
      let fixture = try TranscriptsModelFixture(
        transcriber: StubFileTranscriber(phases: phases, gate: gate, answer: answer)
      )
      fixture.model.openFiles([try fixture.audioFile()])
      return (fixture, try #require(fixture.model.history.first))
    }

    @Test("a dropped file is saved at once, shows its progress, then opens transcribed and titled")
    func dropAndTranscribe() async throws {
      let gate = AsyncGate()
      let (fixture, entry) = try dropGated(gate, phases: [.uploading(fractionSent: 0.5), .transcribing]) { _ in
        FileTranscription(text: "Speaker A: Hi.\n\nSpeaker B: Hey.", plainText: "Hi. Hey.")
      }
      defer { fixture.removeDirectory() }
      let model = fixture.model

      #expect(entry.kind == .file)
      #expect(entry.needsTranscription)
      #expect(model.state == .transcribing(id: entry.id))
      guard case .running(let run) = model.job(for: entry) else {
        Issue.record("expected a running job")
        return
      }
      try await waitUntil { run.phase == .transcribing }

      gate.open()
      try await waitUntil { model.state == .finished }
      #expect(model.jobs.isEmpty)
      #expect(model.openEntry?.id == entry.id)
      #expect(model.history.first?.text == "Speaker A: Hi.\n\nSpeaker B: Hey.")
      #expect(model.availableFacets == TranscriptFacet.allCases)
      #expect(model.fullTurns.map(\.speaker) == ["A", "B"])
      try await waitUntil { model.history.first?.generatedTitle == fixture.chat.title }
    }

    @Test("opening an entry already on its way shows the same run, without starting another")
    func reopenWhileRunning() async throws {
      let gate = AsyncGate()
      let (fixture, entry) = try dropGated(gate) { _ in FileTranscription(text: "Once.", plainText: "Once.") }
      defer { fixture.removeDirectory() }
      let model = fixture.model
      guard case .running(let run) = model.job(for: entry) else {
        Issue.record("expected a running job")
        return
      }
      model.dismiss()

      model.open(entry)

      #expect(model.state == .transcribing(id: entry.id))
      guard case .running(let reopened) = model.job(for: entry) else {
        Issue.record("expected the job to still be running")
        return
      }
      #expect(reopened === run)
      gate.open()
      try await waitUntil { model.state == .finished }
      #expect(fixture.transcriber.requested.count == 1)
    }

    @Test("a drop with no audio or video is refused with a reason and saves nothing")
    func refusesNonAudio() throws {
      let fixture = try TranscriptsModelFixture()
      defer { fixture.removeDirectory() }
      let notes = try fixture.audioFile(named: "notes.txt")

      fixture.model.openFiles([notes, try fixture.audioFile(named: "agenda.pdf")])

      #expect(
        fixture.model.state
          == .failed(fileName: "notes.txt", message: "Choose an audio or video file.")
      )
      #expect(fixture.model.history.isEmpty)
      #expect(TranscriptsModel.accepts(try fixture.audioFile(named: "call.m4a")))
      #expect(!TranscriptsModel.accepts(try #require(URL(string: "https://example.com/call.m4a"))))
    }

    @Test("audio with no speech fails without Try Again, and keeps the entry")
    func noSpeech() async throws {
      let fixture = try TranscriptsModelFixture(transcriber: .answering("  "))
      defer { fixture.removeDirectory() }
      let model = fixture.model

      model.openFiles([try fixture.audioFile()])
      let entry = try #require(model.history.first)

      try await waitUntil { if case .failed = model.state { true } else { false } }
      #expect(model.state == .failed(fileName: entry.title, message: "Blurt couldn’t detect speech in this file."))
      #expect(model.history.count == 1)
    }

    @Test("a failure while the page is closed waits for the entry to be opened, then offers Try Again")
    func unseenFailure() async throws {
      let gate = AsyncGate()
      let (fixture, entry) = try dropGated(gate) { _ in throw Offline() }
      defer { fixture.removeDirectory() }
      let model = fixture.model
      model.dismiss()
      #expect(model.state == .idle)
      gate.open()
      try await waitUntil {
        if case .failed(_, canRetry: true) = model.jobs[entry.id] { true } else { false }
      }

      model.open(entry)

      guard case let .failed(_, _, retry) = model.state else {
        Issue.record("expected the failure, got \(model.state)")
        return
      }
      #expect(retry?.id == entry.id)
      #expect(model.jobs[entry.id] == nil)

      model.transcribe(entry)
      try await waitUntil { fixture.transcriber.requested.count == 2 }
    }

    @Test("deleting an entry mid-run stops the run, and its answer fills nothing in")
    func deleteWhileRunning() throws {
      let gate = AsyncGate()
      let (fixture, entry) = try dropGated(gate) { _ in FileTranscription(text: "Too late.", plainText: "Too late.") }
      defer { fixture.removeDirectory() }
      let model = fixture.model
      let url = try #require(entry.fileURL)

      model.delete(entry)

      #expect(model.history.isEmpty)
      #expect(model.jobs.isEmpty)
      #expect(model.state == .idle)
      gate.open()
      // A file the user brought is theirs: deleting the entry leaves it.
      #expect(FileManager.default.fileExists(atPath: url.path))
      #expect(model.history.isEmpty)
    }
  }
#endif
