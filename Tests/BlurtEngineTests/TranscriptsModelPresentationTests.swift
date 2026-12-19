#if os(macOS)
  import Foundation
  import Testing

  @testable import BlurtEngine

  /// What the transcript page and the Library's rows say about the model's
  /// state: the page's heading, VoiceOver's announcements, and each row's hint.
  @Suite("Transcripts model: what the page and rows say")
  @MainActor
  struct TranscriptsModelPresentationTests {
    @Test("the page is headed by a transcript's title, a file going up, or a failure — not a dictation or a recording")
    func pageTitle() async throws {
      let gate = AsyncGate()
      let fixture = try TranscriptsModelFixture.failing(at: gate)
      defer { fixture.removeDirectory() }
      let model = fixture.model
      #expect(!model.showsPageTitle)
      #expect(model.pageTitle.isEmpty)

      model.add(SavedTranscript(kind: .dictation, date: .now, text: "Pick up milk."))
      #expect(!model.showsPageTitle)
      #expect(model.pageTitle == "Pick up milk.")
      model.dismiss()

      model.openFiles([try fixture.audioFile(named: "standup.m4a")])
      #expect(model.showsPageTitle)
      #expect(model.pageTitle == "standup.m4a")
      gate.open()
      try await waitUntil { if case .failed = model.state { true } else { false } }
      #expect(model.showsPageTitle)
      #expect(model.pageTitle == "standup.m4a")
      #expect(model.state.announcement == "Check your internet connection and try again.")
      model.dismiss()

      model.startRecording()
      #expect(!model.showsPageTitle)
      #expect(model.pageTitle == "Recording")
      model.discardRecording()
    }

    @Test("a saved file or recording shows its title once open")
    func transcriptTitle() throws {
      let fixture = try TranscriptsModelFixture()
      defer { fixture.removeDirectory() }

      fixture.model.add(
        SavedTranscript(kind: .file, date: .now, text: "Speaker A: Hi.", generatedTitle: "Quarterly Review")
      )

      #expect(fixture.model.showsPageTitle)
      #expect(fixture.model.pageTitle == "Quarterly Review")
    }

    @Test("VoiceOver hears a transcript ready, a recording start and a failure's reason, and nothing else")
    func announcements() {
      #expect(TranscriptsModel.State.finished.announcement == "Transcript ready")
      #expect(TranscriptsModel.State.recording.announcement == "Recording")
      #expect(TranscriptsModel.State.failed(fileName: "a.m4a", message: "No speech.").announcement == "No speech.")
      #expect(TranscriptsModel.State.idle.announcement == nil)
      #expect(TranscriptsModel.State.finishingRecording.announcement == nil)
      #expect(TranscriptsModel.State.transcribing(id: UUID()).announcement == nil)
    }

    @Test("a row's hint says what opening it does: the transcript, the progress, the failure, or a new run")
    func rowHints() async throws {
      let gate = AsyncGate()
      let fixture = try TranscriptsModelFixture.failing(at: gate)
      defer { fixture.removeDirectory() }
      let model = fixture.model
      let dictation = SavedTranscript(kind: .dictation, date: .now, text: "Hello.")
      let kept = SavedTranscript(kind: .recording, date: .now, text: "", fileURL: try fixture.audioFile())

      #expect(model.rowHint(for: dictation) == "Opens the transcript")
      #expect(model.rowHint(for: kept) == "Starts transcription")

      model.openFiles([try fixture.audioFile(named: "call.m4a")])
      let running = try #require(model.history.first)
      #expect(model.rowHint(for: running) == "Shows transcription progress")
      model.dismiss()
      gate.open()
      try await waitUntil { model.rowHint(for: running) == "Shows why transcription stopped" }
    }
  }
#endif
