#if os(macOS)
  import Foundation
  import Testing

  @testable import BlurtEngine

  /// Edge cases around recording teardown, realtime session ordering, and
  /// detached facet transforms racing diarization (#904, #905, #906).
  @Suite("Transcripts model: recording edge cases")
  @MainActor
  struct TranscriptsModelRecordingEdgeTests {
    private static let heard = "Let's go over the hiring plan."
    private static let diarized = "Speaker A: Hi.\n\nSpeaker B: Hey."

    private func recordAndHear(_ fixture: TranscriptsModelFixture) async throws -> StubLiveSession {
      try await fixture.recordAndHear(Self.heard)
    }

    @Test("a hung realtime finish times out and saves the recording instead of wedging the UI")
    func finishingTimesOutGracefully() async throws {
      let fixture = try TranscriptsModelFixture(transcriber: .answering(""))
      defer { fixture.removeDirectory() }
      let model = fixture.model
      let clock = TestClock()
      let session = try await recordAndHear(fixture)
      let hungFinish = AsyncGate()
      session.holdFinish(on: hungFinish)

      model.stopRecording(byUser: true, on: clock)
      #expect(model.state == .finishingRecording)
      await clock.waitUntilSleeping(for: ActiveRecording.finishingTimeout)
      clock.advance(by: ActiveRecording.finishingTimeout)

      try await waitUntil { model.state == .finished }
      try await waitUntil { session.cancelled }
      #expect(model.history.first?.text == Self.heard)
      hungFinish.open()
    }

    @Test("discardRecording escapes a stuck finishingRecording state")
    func discardEscapesFinishing() async throws {
      let fixture = try TranscriptsModelFixture()
      defer { fixture.removeDirectory() }
      let model = fixture.model
      let clock = TestClock()
      let session = try await recordAndHear(fixture)
      let fileURL = try #require(model.recording?.url)
      let hungFinish = AsyncGate()
      session.holdFinish(on: hungFinish)

      model.stopRecording(byUser: true, on: clock)
      #expect(model.state == .finishingRecording)
      model.discardRecording()

      try await waitUntil { session.cancelled }
      #expect(model.state == .idle && model.history.isEmpty)
      #expect(!FileManager.default.fileExists(atPath: fileURL.path))
      hungFinish.open()
    }

    @Test("discarding during startup waits for realtime.start() before calling cancel()")
    func cancelOrdersAfterStart() async throws {
      let fixture = try TranscriptsModelFixture()
      defer { fixture.removeDirectory() }
      let model = fixture.model
      let startGate = AsyncGate()
      model.startRecording()
      let session = try #require(fixture.session)
      session.holdStart(on: startGate)
      model.discardRecording()
      startGate.open()
      try await waitUntil { session.cancelled }
      #expect(session.events == ["start", "cancel"])
    }

    @Test("a detached pre-diarization transform never overwrites a diarized transcript's results")
    func staleTransformIgnoredAfterDiarization() async throws {
      let diarizeGate = AsyncGate()
      let transformGate = AsyncGate()
      let answer = Self.diarized
      let chat = ScriptedTranscriptChat(result: "Stale summary")
      chat.holdTransforms(on: transformGate)
      let fixture = try TranscriptsModelFixture(
        transcriber: StubFileTranscriber(gate: diarizeGate) { _ in FileTranscription(text: answer, plainText: "Hi.") },
        chat: chat
      )
      defer { fixture.removeDirectory() }
      let model = fixture.model

      _ = try await recordAndHear(fixture)
      model.stopRecording()
      try await waitUntil { model.state == .finished }
      let entry = try #require(model.openEntry)
      model.select(.summary)
      try await waitUntil { chat.transforms == 1 }

      // Starting a new recording clears `tasks = [:]` without cancelling the in-flight summary.
      model.startRecording()
      model.discardRecording()

      // Diarization replaces `entry`'s transcript and clears cached results.
      diarizeGate.open()
      try await waitUntil { model.history.first { $0.id == entry.id }?.text == Self.diarized }

      // Now the pre-diarization summary resolves; it must be discarded.
      transformGate.open()
      await Task.yield()
      let updated = try #require(model.history.first { $0.id == entry.id })
      #expect(updated.results[TranscriptFacet.summary.rawValue] == nil)
    }
  }
#endif
