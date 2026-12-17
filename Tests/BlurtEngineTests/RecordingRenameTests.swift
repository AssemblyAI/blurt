#if os(macOS)
  import Foundation
  import Testing

  @testable import BlurtEngine

  @Suite("Renaming saved recordings")
  @MainActor
  struct RecordingRenameTests {
    @Test("A rename changes the open page, search and saved name, keeping the audio and cached work")
    func rename() async throws {
      let fixture = try TranscriptsModelFixture()
      defer { fixture.removeDirectory() }
      let model = fixture.model
      let audio = try fixture.audioFile()
      let entry = SavedTranscript(
        kind: .recording,
        date: .now,
        text: "Speaker A: Hi.",
        fileURL: audio,
        plainText: "Hi.",
        generatedTitle: "Old title",
        results: ["summary": "Greeting"]
      )
      model.history = [entry]
      model.open(entry)
      model.select(.summary)
      model.renameRecording(entry, to: "  Café\nlaunch  ")

      #expect(model.pageTitle == "Café launch")
      #expect(model.selectedText == "Greeting")
      #expect(LibraryFilter.recordings.entries(in: model.history, matching: "cafe").map(\.id) == [entry.id])
      #expect(LibraryFilter.all.entries(in: model.history, matching: "Old title").isEmpty)
      try await waitUntil { fixture.saved().first?.title == "Café launch" }
      let saved = try #require(fixture.saved().first)
      #expect(saved.audioURL == audio)
      #expect(FileManager.default.fileExists(atPath: audio.path))
      #expect(saved.generatedTitle == entry.generatedTitle)
      #expect(saved.text == entry.text)
      #expect(saved.plainText == entry.plainText)
      #expect(saved.results == entry.results)
    }

    @Test("A late title and a replacement transcript both respect a name chosen before the first title")
    func lateTitle() async throws {
      let entry = SavedTranscript(kind: .recording, date: .now, text: "Hi.", fileURL: URL(filePath: "/tmp/call.m4a"))
      let fixture = try TranscriptsModelFixture(saved: [entry], apiKey: nil)
      defer { fixture.removeDirectory() }
      let model = fixture.model
      try await waitUntil { !model.history.isEmpty }
      model.renameRecording(entry, to: "First call")
      // A request holding the original snapshot returns after the rename.
      await model.applyTitle(to: entry)
      #expect(model.history.first?.generatedTitle == nil)
      let result = FileTranscription(text: "Speaker A: Hi.", plainText: "Hi.")
      let filled = try #require(model.fillIn(entry.id, with: result))
      await model.applyTitle(to: filled)
      #expect(fixture.chat.titles == 1)
      #expect(filled.title == "First call")
      model.renameRecording(filled, to: "Second name")
      #expect(model.history.first?.title == "Second name")
    }

    @Test("Blank, unchanged, deleted and non-recording edits leave history alone")
    func ignoredEdits() throws {
      let fixture = try TranscriptsModelFixture()
      defer { fixture.removeDirectory() }
      let model = fixture.model
      let entries = SavedTranscript.Kind.allCases.map { SavedTranscript(kind: $0, date: .now, text: "Original") }
      model.history = entries
      for entry in entries {
        model.renameRecording(entry, to: entry.kind == .recording ? " \n " : "New")
        model.renameRecording(entry, to: " Original ")
      }
      model.renameRecording(SavedTranscript(kind: .recording, date: .now, text: "Gone"), to: "New")
      #expect(model.history == entries)
    }
  }
#endif
