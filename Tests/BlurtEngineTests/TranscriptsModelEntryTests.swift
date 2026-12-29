#if os(macOS)
  import Foundation
  import Testing

  @testable import BlurtEngine

  /// Which history entry a change lands on, and what the open page shows of it.
  @Suite("Transcripts model: saved entries")
  @MainActor
  struct TranscriptsModelEntryTests {
    private static let text = "Speaker A: Hi."

    private func recording(text: String = Self.text, plain: String? = nil, title: String? = nil) -> SavedTranscript {
      SavedTranscript(kind: .recording, date: .now, text: text, plainText: plain, generatedTitle: title)
    }

    @Test("with a repeated ID, a title and a rename land on the newest row, which stays the open one")
    func repeatedID() async throws {
      let fixture = try TranscriptsModelFixture()
      defer { fixture.removeDirectory() }
      let model = fixture.model
      let newest = recording()
      let stale = SavedTranscript(kind: .recording, date: .distantPast, text: Self.text, id: newest.id)
      model.history = [newest, stale]
      model.open(newest)

      await model.applyTitle(to: newest)
      #expect(model.history.map(\.generatedTitle) == [fixture.chat.title, nil])
      model.renameRecording(newest, to: "Launch call")
      #expect(model.history.map(\.customTitle) == ["Launch call", nil])
      #expect(model.openEntry == model.history.first)
    }

    /// The title an entry ends with when one asked for its first text arrives.
    private func title(arrivingOver existing: String?, holding current: String) async throws -> String? {
      let fixture = try TranscriptsModelFixture(chat: ScriptedTranscriptChat(title: "New title"))
      defer { fixture.removeDirectory() }
      let asked = recording()
      var held = asked
      held.replaceTranscript(current, plain: "Hi.")
      held.generatedTitle = existing
      fixture.model.history = [held]
      await fixture.model.applyTitle(to: asked)
      return fixture.model.history.first?.generatedTitle
    }

    @Test("a title for the current text replaces the old one; a title for replaced text only fills a gap")
    func lateTitle() async throws {
      #expect(try await title(arrivingOver: "Old title", holding: Self.text) == "New title")
      #expect(try await title(arrivingOver: "Old title", holding: "Speaker B: Hey.") == "Old title")
      #expect(try await title(arrivingOver: nil, holding: "Speaker B: Hey.") == "New title")
    }

    @Test("a saved result named after the transcript never stands in for it")
    func resultNamedFull() throws {
      let fixture = try TranscriptsModelFixture()
      defer { fixture.removeDirectory() }
      var entry = recording(title: "Call")
      entry.results = [TranscriptFacet.full.rawValue: "Stray", TranscriptFacet.summary.rawValue: "Greeting"]

      fixture.model.open(entry)

      #expect(fixture.model.contents == [.full: .ready(Self.text), .summary: .ready("Greeting")])
    }

    @Test("replacing the transcript drops its results, and leaves Plain text only when there is none")
    func replacedWhileOnPlain() throws {
      let fixture = try TranscriptsModelFixture()
      defer { fixture.removeDirectory() }
      let model = fixture.model
      var entry = recording(plain: "Hi.", title: "Call")
      entry.results = [TranscriptFacet.summary.rawValue: "Greeting"]
      model.open(entry)
      model.select(.plain)

      model.refreshReplacedTranscript(of: recording(plain: "Hey."))
      #expect(model.selection == .plain)
      #expect(model.contents == [.full: .ready(Self.text), .plain: .ready("Hey.")])

      model.refreshReplacedTranscript(of: recording())
      #expect(model.selection == .full)
      #expect(model.contents == [.full: .ready(Self.text)])
    }

    @Test("a single change is written to disk without another to push it out")
    func singleSave() async throws {
      let fixture = try TranscriptsModelFixture(saved: [recording(title: "Call")])
      defer { fixture.removeDirectory() }
      // Reading the saved history in writes too, so it has to be over first.
      try await waitUntil { fixture.model.history.count == 1 }
      var ring = RecentDictations()
      ring.record("First.", at: .now)

      fixture.model.saveDictations(from: ring)

      try await waitUntil { fixture.saved().map(\.text) == ["First.", Self.text] }
    }
  }
#endif
