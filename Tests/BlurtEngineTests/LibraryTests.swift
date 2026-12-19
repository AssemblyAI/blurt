import Foundation
import Testing

@testable import BlurtEngine

/// The Library's rules, apart from the window that draws them: which kind an
/// entry is, what a filter and a search show, the day headings, each row's
/// details and their cache, and where the selection goes after a delete.
@Suite("Library")
struct LibraryTests {
  private static let english = Locale(identifier: "en_US")
  private static let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
    return calendar
  }()

  /// Noon UTC on Monday, 15 June 2026: the `now` every heading is read at.
  private static let now = Date(timeIntervalSince1970: 1_781_524_800)

  /// The host's name for each kind, as a test spells it.
  private static func kindName(_ kind: LibraryKind) -> String { "\(kind)" }

  private static func entry(
    _ kind: SavedTranscript.Kind,
    text: String = "Hello there",
    daysAgo: Double = 0,
    id: UUID = UUID(),
    fileURL: URL? = nil,
    style: String? = nil,
    request: String? = nil
  ) -> SavedTranscript {
    SavedTranscript(
      kind: kind,
      date: now.addingTimeInterval(-daysAgo * 86_400),
      text: text,
      id: id,
      fileURL: fileURL,
      style: style,
      request: request
    )
  }

  // MARK: - Kinds and filters

  @Test("a read-aloud with a request is an answer, and Spoken shows both")
  func answersAreTheirOwnKind() {
    let reading = Self.entry(.readAloud)
    let answer = Self.entry(.readAloud, request: "What does this mean?")

    #expect(LibraryKind(reading) == .readAloud)
    #expect(LibraryKind(answer) == .ask)
    #expect(LibraryFilter.spoken.includes(reading))
    #expect(LibraryFilter.spoken.includes(answer))
    #expect(!LibraryFilter.dictations.includes(answer))
  }

  @Test("each filter shows its own kind, in history order")
  func filterByKind() {
    let history = [Self.entry(.dictation), Self.entry(.recording), Self.entry(.file), Self.entry(.dictation)]

    #expect(LibraryFilter.all.entries(in: history, matching: nil).map(\.id) == history.map(\.id))
    #expect(LibraryFilter.dictations.entries(in: history, matching: "  ").map(\.id) == [history[0].id, history[3].id])
    #expect(LibraryFilter.recordings.entries(in: history, matching: nil).map(\.id) == [history[1].id])
    #expect(LibraryFilter.files.entries(in: history, matching: nil).map(\.id) == [history[2].id])
  }

  @Test("the search is case- and accent-blind, across text, request and task results")
  func search() {
    var withResult = Self.entry(.file, text: "Speaker A: Hi.")
    withResult.results["summary"] = "Budget approved"
    let history = [
      Self.entry(.dictation, text: "Meet at the Café"),
      Self.entry(.readAloud, text: "A long article", request: "Summarize the ROADMAP"),
      withResult,
      Self.entry(.dictation, text: "Nothing to see"),
    ]

    #expect(LibraryFilter.all.entries(in: history, matching: " cafe ").map(\.id) == [history[0].id])
    #expect(LibraryFilter.all.entries(in: history, matching: "roadmap").map(\.id) == [history[1].id])
    #expect(LibraryFilter.all.entries(in: history, matching: "budget").map(\.id) == [history[2].id])
    #expect(LibraryFilter.dictations.entries(in: history, matching: "budget").isEmpty)
  }

  @Test("Smart and straight apostrophes match in both directions, retaining the original range")
  func apostrophes() throws {
    let first = Self.entry(.dictation, text: "🎟️ I’d ask at the café. Can't we?")
    let second = Self.entry(.dictation, text: "Yes, we can’t.")
    let history = [first, second, Self.entry(.dictation, text: "Cant")]
    for query in ["CAN'T", "can’t"] {
      let results = LibraryFilter.dictations.entries(in: history, matching: query)
      #expect(results.map(\.id) == [first.id, second.id])
    }
    let match = try #require(LibraryFilter.Query("I'D ASK AT THE CAFE. CAN’T")?.range(in: first.text))
    #expect(first.text[match] == "I’d ask at the café. Can't")
  }

  // MARK: - Days

  @Test("days are headed Today, Yesterday, a weekday, a date this year, then a full date")
  func headings() {
    let history = [
      Self.entry(.dictation),
      Self.entry(.dictation, daysAgo: 0.1),
      Self.entry(.dictation, daysAgo: 1),
      Self.entry(.dictation, daysAgo: 3),
      Self.entry(.dictation, daysAgo: 106),
      Self.entry(.dictation, daysAgo: 166),
    ]

    let days = LibraryDay.group(history, now: Self.now, calendar: Self.utc, locale: Self.english) { _ in "" }

    #expect(days.map(\.title) == ["Today", "Yesterday", "Friday", "March 1", "December 31, 2025"])
    #expect(days.first?.rows.count == 2)
  }

  @Test("a row's details: kind, style and words; no count for speech; a missing transcript says so")
  func details() throws {
    let audio = try #require(URL(string: "file:///tmp/call.m4a"))
    let name = Self.kindName

    #expect(
      LibraryDay.details(of: Self.entry(.dictation, style: "Formal"), kindName: name) == "dictation · Formal · 2 words")
    #expect(LibraryDay.details(of: Self.entry(.dictation, text: "Hi"), kindName: name) == "dictation · 1 word")
    #expect(LibraryDay.details(of: Self.entry(.readAloud), kindName: name) == "readAloud")
    #expect(LibraryDay.details(of: Self.entry(.readAloud, request: "Why?"), kindName: name) == "ask")
    let untranscribed = Self.entry(.recording, text: "", fileURL: audio)
    #expect(LibraryDay.details(of: untranscribed, kindName: name) == "recording · Not transcribed")
    #expect(LibraryDay.details(of: untranscribed, failed: true, kindName: name) == "recording · Couldn’t transcribe")
  }

  @Test("cached details are kept while their inputs hold, and worked out again when one changes")
  func detailsCache() throws {
    let audio = try #require(URL(string: "file:///tmp/call.m4a"))
    let id = UUID()
    var calls = 0
    let counted: (LibraryKind) -> String = { kind in
      calls += 1
      return "\(kind)"
    }
    var details = LibraryDetails()
    details.update(from: [Self.entry(.dictation, id: id, style: "Formal")]) { _ in "" }
    #expect(details[id] == "Formal · 2 words")

    details.update(from: [Self.entry(.recording, text: "", id: id, fileURL: audio)], kindName: counted)
    details.update(from: [Self.entry(.recording, text: "", id: id, fileURL: audio)], kindName: counted)
    #expect(calls == 1)
    #expect(details[id] == "recording · Not transcribed")

    // The same empty text, but no audio to transcribe now: not "Not transcribed".
    details.update(from: [Self.entry(.recording, text: "", id: id)], kindName: counted)
    #expect(calls == 2)
    #expect(details[id] == "recording")

    details.update(from: [Self.entry(.recording, text: "Three whole words", id: id)], kindName: counted)
    #expect(details[id] == "recording · 3 words")

    details.update(from: [], kindName: counted)
    #expect(details[id] == nil)
  }

  // MARK: - Selection

  @Test("after a delete the next row takes the selection, else the one before, across days")
  func selectionAfterDelete() {
    let history = [Self.entry(.dictation), Self.entry(.dictation, daysAgo: 1), Self.entry(.dictation, daysAgo: 1)]
    let days = LibraryDay.group(history, now: Self.now, calendar: Self.utc, locale: Self.english) { _ in "" }
    let ids = history.map(\.id)

    #expect(days.map(\.rows.count) == [1, 2])
    #expect(days.selection(afterDeleting: ids[0]) == ids[1])
    #expect(days.selection(afterDeleting: ids[2]) == ids[1])
    #expect(days.selection(afterDeleting: UUID()) == nil)
    let only = LibraryDay.group([history[0]], now: Self.now, calendar: Self.utc, locale: Self.english) { _ in "" }
    #expect(only.selection(afterDeleting: ids[0]) == nil)
    #expect(days.lists(ids[2]))
    #expect(!only.lists(ids[2]))
  }

  @Test("a run's progress as VoiceOver says it")
  func spokenProgress() {
    #expect(FileTranscriptionPhase.transcribing.spokenProgress == "Transcribing")
    #expect(FileTranscriptionPhase.uploading(fractionSent: 0.4).spokenProgress.hasPrefix("Uploading, 40"))
  }
}
