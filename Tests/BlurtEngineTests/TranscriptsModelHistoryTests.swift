#if os(macOS)
  import Foundation
  import Testing

  @testable import BlurtEngine

  /// The Library and the transcript sheet on doubles: the saved history read
  /// in and written out, dictations and deletions, the facets fetched once and
  /// kept, the Custom request, and what Play plays.
  @Suite("Transcripts model: history and facets")
  @MainActor
  struct TranscriptsModelHistoryTests {
    private static let transcript = "Speaker A: Hi.\n\nSpeaker B: Hey."

    /// A transcript added and open in the sheet.
    private func openTranscript(_ fixture: TranscriptsModelFixture) -> SavedTranscript {
      let entry = SavedTranscript(kind: .file, date: .now, text: Self.transcript, plainText: "Hi. Hey.")
      fixture.model.add(entry)
      return entry
    }

    @Test("the saved history is read in, and an untitled transcript in it is titled once")
    func loadsAndTitles() async throws {
      let untitled = SavedTranscript(kind: .file, date: .now, text: Self.transcript)
      let fixture = try TranscriptsModelFixture(saved: [untitled])
      defer { fixture.removeDirectory() }

      try await waitUntil { fixture.model.history.first?.generatedTitle == fixture.chat.title }
      #expect(fixture.model.history.map(\.id) == [untitled.id])
      #expect(fixture.chat.titles == 1)
    }

    @Test("a new transcript opens on Full with its speakers, is titled, and is written to disk")
    func addOpensAndSaves() async throws {
      let fixture = try TranscriptsModelFixture()
      defer { fixture.removeDirectory() }
      let model = fixture.model

      let entry = openTranscript(fixture)

      #expect(model.state == .finished)
      #expect(model.selection == .full)
      #expect(model.selectedText == Self.transcript)
      #expect(model.fullTurns.map(\.speaker) == ["A", "B"])
      try await waitUntil { model.history.first?.generatedTitle == fixture.chat.title }
      try await waitUntil { fixture.saved().first?.generatedTitle == fixture.chat.title }
      #expect(fixture.saved().map(\.id) == [entry.id])
    }

    @Test("a facet is fetched once, saved on the entry, and served from there after")
    func facetFetchedOnce() async throws {
      let fixture = try TranscriptsModelFixture()
      defer { fixture.removeDirectory() }
      let model = fixture.model
      let entry = openTranscript(fixture)

      model.select(.summary)
      try await waitUntil { model.contents[.summary] == .ready(fixture.chat.result) }
      #expect(model.history.first?.results[TranscriptFacet.summary.rawValue] == fixture.chat.result)

      model.select(.full)
      model.select(.summary)
      model.reset()
      model.open(try #require(model.history.first { $0.id == entry.id }))
      model.select(.summary)

      #expect(model.selectedText == fixture.chat.result)
      #expect(fixture.chat.transforms == 1)
    }

    @Test("a repeated ID in saved history keeps a fetched facet on the newest row")
    func facetOnNewestRow() async throws {
      let newest = SavedTranscript(kind: .file, date: .now, text: Self.transcript)
      let stale = SavedTranscript(kind: .file, date: .distantPast, text: Self.transcript, id: newest.id)
      let fixture = try TranscriptsModelFixture()
      defer { fixture.removeDirectory() }
      let model = fixture.model
      model.history = [newest, stale]

      model.open(newest)
      model.select(.summary)
      try await waitUntil { model.contents[.summary] == .ready(fixture.chat.result) }

      #expect(model.history.map { $0.results[TranscriptFacet.summary.rawValue] } == [fixture.chat.result, nil])
    }

    @Test("a facet that fails says so, and Try Again fetches it")
    func facetRetry() async throws {
      let fixture = try TranscriptsModelFixture()
      defer { fixture.removeDirectory() }
      let model = fixture.model
      _ = openTranscript(fixture)
      fixture.chat.setFailing(true)

      model.select(.keyPoints)
      try await waitUntil { if case .failed = model.contents[.keyPoints] { true } else { false } }
      #expect(model.contents[.keyPoints] == .failed("Check your internet connection and try again."))
      fixture.chat.setFailing(false)
      model.retry()

      try await waitUntil { model.contents[.keyPoints] == .ready(fixture.chat.result) }
      #expect(fixture.chat.transforms == 2)
    }

    @Test("Custom ignores a blank request and saves a trimmed one with its result")
    func customRequest() async throws {
      let fixture = try TranscriptsModelFixture()
      defer { fixture.removeDirectory() }
      let model = fixture.model
      _ = openTranscript(fixture)

      model.applyCustom("   ")
      #expect(model.selection == .full)

      model.applyCustom("  List the dates  ")
      #expect(model.customRequest == "List the dates")
      #expect(model.selection == .custom)
      try await waitUntil { model.contents[.custom] == .ready(fixture.chat.result) }
      #expect(model.history.first?.customRequest == "List the dates")
    }

    @Test("dictations are saved once each, however often the ring is pushed")
    func dictationsOnce() throws {
      let fixture = try TranscriptsModelFixture()
      defer { fixture.removeDirectory() }
      var ring = RecentDictations()

      ring.record("First.", at: .now)
      fixture.model.saveDictations(from: ring)
      ring.record("Second.", at: .now)
      fixture.model.saveDictations(from: ring)
      fixture.model.saveDictations(from: ring)

      #expect(fixture.model.history.map(\.text) == ["Second.", "First."])
      #expect(fixture.model.history.allSatisfy { $0.kind == .dictation })
    }

    @Test("deleting a recording deletes its audio and stops it playing; the sheet closes")
    func deleteOwnedAudio() throws {
      let fixture = try TranscriptsModelFixture()
      defer { fixture.removeDirectory() }
      let model = fixture.model
      let audio = try fixture.audioFile(named: "recording.m4a")
      let entry = SavedTranscript(kind: .recording, date: .now, text: "Hello.", fileURL: audio)
      model.add(entry)
      model.togglePlayShown()
      #expect(model.showsOriginalAudio)
      #expect(model.isPlayingShown)

      model.delete(entry)

      #expect(model.history.isEmpty)
      #expect(!FileManager.default.fileExists(atPath: audio.path))
      #expect(fixture.player.playingID == nil)
      #expect(model.state == .idle)
    }

    @Test("a paused file resumes without reopening, and deleting it drops playback but preserves the source")
    func pausedFile() throws {
      let fixture = try TranscriptsModelFixture()
      defer { fixture.removeDirectory() }
      let model = fixture.model
      let url = try fixture.audioFile(named: "interview.m4a")
      let entry = SavedTranscript(kind: .file, date: .now, text: "Hello.", fileURL: url)
      model.add(entry)
      model.togglePlayShown()
      fixture.player.pause()
      #expect(model.isPaused(entry))
      #expect(!model.isPlayingShown)
      model.togglePlayback(entry)
      #expect(model.isPlayingShown)
      #expect(!model.isPaused(entry))
      #expect(fixture.player.played.count == 1)
      fixture.player.pause()
      model.delete(entry)
      #expect(fixture.player.pausedID == nil)
      #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @Test("Play on a task result reads it aloud, and switching facets stops the reading")
    func readsTaskResult() async throws {
      let fixture = try TranscriptsModelFixture()
      defer { fixture.removeDirectory() }
      let model = fixture.model
      _ = openTranscript(fixture)
      model.select(.summary)
      try await waitUntil { model.selectedText == fixture.chat.result }

      #expect(!model.showsOriginalAudio)
      model.togglePlayShown()
      #expect(model.isPlayingShown)
      model.select(.full)

      #expect(model.reading.facet == nil)
      #expect(!model.isPreparingShown)
      #expect(fixture.player.played.isEmpty)
    }

    @Test("editing Custom Request, replacing the transcript, and stopReading each stop active Read Aloud")
    func stopReadingOnReplaceAndWindowClose() async throws {
      let fixture = try TranscriptsModelFixture()
      defer { fixture.removeDirectory() }
      let model = fixture.model
      let entry = openTranscript(fixture)

      model.applyCustom("Short summary")
      try await waitUntil { model.selectedText == fixture.chat.result }
      model.togglePlayShown()
      #expect(model.isPlayingShown)

      model.applyCustom("Shorter summary")
      #expect(model.reading.facet == nil)

      try await waitUntil { model.selectedText == fixture.chat.result }
      model.togglePlayShown()
      #expect(model.isPlayingShown)
      model.refreshReplacedTranscript(of: entry)
      #expect(model.reading.facet == nil)

      try await waitUntil { model.selectedText == fixture.chat.result }
      model.togglePlayShown()
      #expect(model.isPlayingShown)
      model.stopReading()
      #expect(model.reading.facet == nil)
    }

    @Test("openFiles transcribes every dropped audio file, opening the first and queuing the rest")
    func openFilesQueuesMultipleFiles() async throws {
      let gate = AsyncGate()
      let fixture = try TranscriptsModelFixture.failing(at: gate)
      defer { fixture.removeDirectory() }
      let model = fixture.model
      let first = try fixture.audioFile(named: "first.m4a")
      let second = try fixture.audioFile(named: "second.m4a")
      model.openFiles([first, second])
      #expect(model.pageTitle == "first.m4a")
      #expect(model.history.count == 2)
      #expect(model.jobs.count == 2)
      gate.open()
      try await waitUntil { model.jobs.values.allSatisfy { if case .failed = $0 { true } else { false } } }
    }
  }
#endif
