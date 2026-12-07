#if os(macOS)
  import Foundation
  import Testing

  @testable import BlurtEngine

  /// The main window's Record button, end to end on doubles: what a recording
  /// captures and streams, how each way it can end — Stop, Discard, a failed
  /// socket, a recorder that won't resume, the app quitting — leaves the
  /// Library, and what it refuses while the sheet is busy.
  @Suite("Transcripts model: recording")
  @MainActor
  struct TranscriptsModelRecordingTests {
    /// The live text a recording's one turn leaves.
    private static let heard = "Let's go over the hiring plan."
    /// What the stub transcriber answers: the diarized pass.
    private static let diarized = "Speaker A: Hi.\n\nSpeaker B: Hey."

    /// Starts a recording and has the live session hear `heard`.
    private func recordAndHear(_ fixture: TranscriptsModelFixture) async throws -> StubLiveSession {
      fixture.model.startRecording()
      let session = try #require(fixture.session)
      session.say(Self.heard, order: 0)
      try await waitUntil { !fixture.model.live.finals.isEmpty }
      return session
    }

    @Test("without a key, Record says so and captures nothing")
    func noKey() throws {
      let fixture = try TranscriptsModelFixture(apiKey: nil)
      defer { fixture.removeDirectory() }

      fixture.model.startRecording()

      #expect(
        fixture.model.state == .failed(fileName: "Recording", message: BlurtError.apiKeyMissing.localizedDescription)
      )
      #expect(fixture.recorder.calls.isEmpty)
      #expect(fixture.session == nil)
    }

    @Test("a recorder that can't start fails the page, and its session is closed unopened")
    func recorderFailsToStart() async throws {
      let fixture = try TranscriptsModelFixture(recorder: StubRecordingCapture(failsToStart: true))
      defer { fixture.removeDirectory() }

      fixture.model.startRecording()

      guard case let .failed(fileName, _, retry) = fixture.model.state else {
        Issue.record("expected a failure, got \(fixture.model.state)")
        return
      }
      #expect(fileName == "Recording")
      #expect(retry == nil)
      #expect(fixture.model.recording == nil)
      let session = try #require(fixture.session)
      #expect(!session.started)
      try await waitUntil { session.cancelled }
    }

    @Test("audio streams to the session, turns show live, and Stop saves, opens and diarizes them")
    func recordAndStop() async throws {
      let fixture = try TranscriptsModelFixture()
      defer { fixture.removeDirectory() }
      let model = fixture.model

      let session = try await recordAndHear(fixture)
      #expect(model.state == .recording)
      try await waitUntil { session.started }
      fixture.recorder.feed(Data([1, 2, 3]))
      try await waitUntil { session.sent == [Data([1, 2, 3])] }
      #expect(model.live.text.contains(Self.heard))

      model.stopRecording()
      #expect(model.state == .finishingRecording)
      try await waitUntil { model.state == .finished }

      #expect(session.finished)
      #expect(fixture.recorder.calls == ["start", "stop"])
      let entry = try #require(model.history.first)
      #expect(entry.kind == .recording)
      #expect(model.openEntry?.id == entry.id)
      // The diarized pass replaces the live text, in the history and the sheet.
      try await waitUntil { model.history.first?.text == Self.diarized }
      #expect(model.history.first?.plainText == "Hi. Hey.")
      #expect(model.contents[.full] == .ready(Self.diarized))
      try await waitUntil { model.history.first?.generatedTitle == fixture.chat.title }
    }

    @Test("a recording that heard nothing live is kept untranscribed and sent to the async pass")
    func nothingHeardLive() async throws {
      let fixture = try TranscriptsModelFixture()
      defer { fixture.removeDirectory() }
      let model = fixture.model

      model.startRecording()
      model.stopRecording()
      try await waitUntil { model.state == .finished }

      #expect(model.history.count == 1)
      #expect(model.history.first?.kind == .recording)
      #expect(model.history.first?.text == Self.diarized)
      #expect(fixture.transcriber.requested.count == 1)
      #expect(model.jobs.isEmpty)
    }

    @Test("Discard deletes the file, cancels the session and saves nothing")
    func discard() async throws {
      let fixture = try TranscriptsModelFixture()
      defer { fixture.removeDirectory() }
      let model = fixture.model

      let session = try await recordAndHear(fixture)
      let url = try #require(model.recording?.url)
      #expect(FileManager.default.fileExists(atPath: url.path))

      model.discardRecording()

      #expect(model.state == .idle)
      #expect(model.history.isEmpty)
      #expect(!FileManager.default.fileExists(atPath: url.path))
      try await waitUntil { session.cancelled }
      #expect(fixture.transcriber.requested.isEmpty)
    }

    @Test("Pause stops the recorder and the clock; Resume carries on with the clock moved on")
    func pauseAndResume() throws {
      let fixture = try TranscriptsModelFixture()
      defer { fixture.removeDirectory() }
      let model = fixture.model

      model.startRecording()
      let started = model.clockStart
      model.togglePause()
      #expect(model.isPaused)
      #expect(model.isRecording)

      model.togglePause()

      #expect(!model.isPaused)
      #expect(model.clockStart >= started)
      #expect(fixture.recorder.calls == ["start", "pause", "resume"])
      #expect(model.state == .recording)
    }

    @Test("a recorder that can't resume ends the recording and keeps what was heard")
    func resumeFails() async throws {
      let fixture = try TranscriptsModelFixture(recorder: StubRecordingCapture(failsToResume: true))
      defer { fixture.removeDirectory() }
      let model = fixture.model

      let session = try await recordAndHear(fixture)
      model.togglePause()
      model.togglePause()

      try await waitUntil { model.state == .finished }
      try await waitUntil { session.cancelled }
      #expect(model.history.first?.kind == .recording)
      #expect(model.recording == nil)
    }

    @Test("a socket that fails mid-recording stops it and saves the recording")
    func socketFails() async throws {
      let fixture = try TranscriptsModelFixture()
      defer { fixture.removeDirectory() }
      let model = fixture.model

      let session = try await recordAndHear(fixture)
      session.fail()

      try await waitUntil { model.state == .finished }
      #expect(fixture.recorder.calls.last == "stop")
      #expect(model.history.first?.kind == .recording)
      // The async pass transcribes the whole file, over the cut-short live text.
      try await waitUntil { model.history.first?.text == Self.diarized }
    }

    @Test("quitting mid-recording closes the file and writes it to the saved history at once")
    func quitWhileRecording() async throws {
      let fixture = try TranscriptsModelFixture()
      defer { fixture.removeDirectory() }

      _ = try await recordAndHear(fixture)
      fixture.model.prepareForExit()

      #expect(fixture.recorder.calls.last == "stop")
      let saved = fixture.saved()
      #expect(saved.count == 1)
      #expect(saved.first?.kind == .recording)
      #expect(saved.first?.text.contains(Self.heard) == true)
    }

    @Test("Record waits for an open sheet, and Esc never closes a recording")
    func busySheet() throws {
      let fixture = try TranscriptsModelFixture()
      defer { fixture.removeDirectory() }
      let model = fixture.model

      model.add(SavedTranscript(kind: .dictation, date: .now, text: "A note."))
      model.startRecording()
      #expect(fixture.session == nil)
      #expect(model.state == .finished)

      model.dismiss()
      model.startRecording()
      #expect(model.isRecording)
      model.dismiss()
      #expect(model.isRecording)

      let url = try fixture.audioFile()
      model.openFiles([url])
      #expect(model.isRecording)
      #expect(model.history.count == 1)
      model.discardRecording()
    }

    @Test("open ignores a saved entry while recording or finishing, so stopping still saves the recording")
    func openIgnoredWhileRecordingBusy() async throws {
      let fixture = try TranscriptsModelFixture()
      defer { fixture.removeDirectory() }
      let model = fixture.model

      let existing = SavedTranscript(kind: .dictation, date: .now, text: "Earlier note.")
      model.add(existing)
      model.dismiss()

      let session = try await recordAndHear(fixture)
      model.open(existing)
      #expect(model.state == .recording)
      #expect(model.openEntry == nil)

      model.stopRecording()
      #expect(model.state == .finishingRecording)
      model.open(existing)
      #expect(model.state == .finishingRecording)

      try await waitUntil { model.state == .finished }
      #expect(session.finished)
      #expect(fixture.recorder.calls == ["start", "stop"])
      #expect(model.openEntry?.id != existing.id)
      #expect(model.openEntry?.kind == .recording)
    }
  }
#endif
