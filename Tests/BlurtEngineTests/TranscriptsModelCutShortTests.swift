#if os(macOS)
  import Foundation
  import Testing

  @testable import BlurtEngine

  /// Recordings whose live text stops before they do: capture carries on, the
  /// entry says what it's missing, and the audio file is still transcribed
  /// whole, however many launches that takes.
  @Suite("Transcripts model: cut-short recordings")
  @MainActor
  struct TranscriptsModelCutShortTests {
    private static let heard = "Let's go over the hiring plan."
    private static let diarized = "Speaker A: Hi.\n\nSpeaker B: Hey."

    /// A saved recording still owed its full pass.
    private static func cutShortEntry() -> SavedTranscript {
      var entry = SavedTranscript(
        kind: .recording,
        date: Date(timeIntervalSince1970: 1_790_000_000),
        text: heard,
        fileURL: URL(filePath: "/private/tmp/BlurtFixture/Recording.m4a")
      )
      entry.gap = .cutShort
      return entry
    }

    @Test("a socket that fails keeps recording, and Stop transcribes the whole file")
    func socketFails() async throws {
      let fixture = try TranscriptsModelFixture()
      defer { fixture.removeDirectory() }
      let model = fixture.model
      let session = try await fixture.recordAndHear(Self.heard)
      session.fail()
      try await waitUntil { model.liveTextLost }
      #expect(model.isRecording)
      #expect(fixture.recorder.calls == ["start"])
      try await waitUntil { session.cancelled }

      model.stopRecording()
      try await waitUntil { model.history.first?.text == Self.diarized }
      #expect(model.history.first?.isCutShort == false)
      #expect(!session.finished)
      model.startRecording()
      #expect(!model.liveTextLost)
      model.discardRecording()
    }

    @Test("a failed full pass leaves the entry cut short, for Try Again")
    func fullPassFails() async throws {
      let gate = AsyncGate()
      let fixture = try TranscriptsModelFixture.failing(at: gate)
      defer { fixture.removeDirectory() }
      let model = fixture.model
      let session = try await fixture.recordAndHear(Self.heard)
      session.fail()
      try await waitUntil { model.liveTextLost }
      model.stopRecording()
      try await waitUntil { model.state == .finished }
      let entry = try #require(model.openEntry)
      #expect(entry.isCutShort)
      #expect(model.fullPasses == [entry.id])
      gate.open()
      try await waitUntil { model.fullPasses.isEmpty }
      #expect(model.history.first?.text == Self.heard)
      #expect(model.history.first?.isCutShort == true)

      model.retryFullPass(entry)
      #expect(model.fullPasses == [entry.id])
      try await waitUntil { fixture.transcriber.requested.count == 2 && model.fullPasses.isEmpty }
    }

    @Test("a quit mid-recording marks the saved text cut short")
    func quit() async throws {
      let fixture = try TranscriptsModelFixture()
      defer { fixture.removeDirectory() }
      _ = try await fixture.recordAndHear(Self.heard)
      fixture.model.prepareForExit()
      #expect(fixture.saved().first?.isCutShort == true)
    }

    @Test("launch transcribes a cut-short recording again, and saves it whole")
    func resumesAtLaunch() async throws {
      let fixture = try TranscriptsModelFixture(saved: [Self.cutShortEntry()])
      defer { fixture.removeDirectory() }
      try await waitUntil { fixture.model.history.first?.text == Self.diarized }
      #expect(fixture.model.history.first?.isCutShort == false)
    }

    @Test("launch without a key leaves it for later")
    func noKeyAtLaunch() async throws {
      let fixture = try TranscriptsModelFixture(saved: [Self.cutShortEntry()], apiKey: nil)
      defer { fixture.removeDirectory() }
      try await waitUntil { !fixture.model.history.isEmpty }
      #expect(fixture.transcriber.requested.isEmpty)
      #expect(fixture.model.history.first?.isCutShort == true)
    }

    @Test("a full pass that finds no speech keeps the live text and isn't asked for again")
    func fullPassEmpty() async throws {
      let fixture = try TranscriptsModelFixture(saved: [Self.cutShortEntry()], transcriber: .answering(""))
      defer { fixture.removeDirectory() }
      let model = fixture.model
      try await waitUntil { model.history.first?.isCutShort == false }
      #expect(model.history.first?.text == Self.heard)
      if let entry = model.history.first { model.retryFullPass(entry) }
      #expect(model.fullPasses.isEmpty)
    }

    @Test("a cut-short recording's row says it is incomplete")
    func rowDetails() {
      var details = LibraryDetails()
      var entry = Self.cutShortEntry()
      details.update(from: [entry]) { _ in "Recording" }
      #expect(details[entry.id] == "Recording · 6 words · Incomplete")
      entry.gap = nil
      details.update(from: [entry]) { _ in "Recording" }
      #expect(details[entry.id] == "Recording · 6 words")
    }
  }
#endif
