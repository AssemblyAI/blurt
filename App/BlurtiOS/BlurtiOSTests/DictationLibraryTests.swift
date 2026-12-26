import BlurtEngine
import Foundation
import Testing

@testable import BlurtiOSCore

@MainActor
@Suite("Dictation Library")
struct DictationLibraryTests {
  private func makeOpenLibrary(in folder: URL) async -> (TranscriptStore, DictationLibrary) {
    let store = TranscriptStore(url: folder.appending(path: "history.json"))
    let library = DictationLibrary(store: store)
    await library.open()
    return (store, library)
  }

  @Test("Relaunch keeps expanded text, style, order and repeated words beyond the recent ring")
  func relaunch() async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let (store, library) = await makeOpenLibrary(in: folder)
    // TranscriptStore persists whole seconds. Use fixed timestamps for the round-trip comparison.
    let date = Date(timeIntervalSince1970: 1_750_000_000)
    let inbox = folder.appending(path: "inbox")
    let defaults = freshDefaults()
    for offset in 0...RecentDictations.capacity {
      let entry = SavedTranscript(
        kind: .dictation, date: date.addingTimeInterval(Double(offset)), text: "Café email@example.com", style: "Casual"
      )
      #expect(KeyboardResult(entry: entry, duration: 1).enqueue(in: inbox))
    }
    await library.importKeyboardResults(from: inbox, defaults: defaults)
    let newest = try #require(library.entries.first)
    #expect(library.entries.count == RecentDictations.capacity + 1)
    #expect(library.entries.last?.date == date)
    library.delete(newest.id)
    let next = SavedTranscript(kind: .dictation, date: newest.date.addingTimeInterval(1), text: "Another note")
    #expect(KeyboardResult(entry: next, duration: 1).enqueue(in: inbox))
    await library.importKeyboardResults(from: inbox, defaults: defaults)
    let restored = DictationLibrary(store: store)
    await restored.open()
    #expect(restored.entries == library.entries)
    #expect(restored.entries.first?.text == "Another note")
    #expect(!restored.entries.contains { $0.id == newest.id })
    #expect(restored.entries.last?.style == "Casual")
    #expect(LibraryFilter.dictations.entries(in: restored.entries, matching: "cafe").count == RecentDictations.capacity)
  }

  @Test("only the finished note is saved, searchable after reopening, and deletable")
  func note() async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = TranscriptStore(url: folder.appending(path: "notes.json"))
    let library = DictationLibrary(store: store)
    await library.open()
    library.saveNote(" \n  ")
    library.saveNote("  First take.\n\nCafé Friday. \n")
    await library.flush()
    let reopened = DictationLibrary(store: store)
    await reopened.open()
    #expect(reopened.entries.map(\.text) == ["First take.\n\nCafé Friday."])
    let matches = LibraryFilter.dictations.entries(in: reopened.entries, matching: "cafe")
    reopened.delete(try #require(matches.first).id)
    await reopened.flush()
    #expect(store.load().isEmpty)
  }

  @Test("search shows the matched passage without changing the saved dictation")
  func preview() {
    let text = "Here is a long preamble to the Café meeting."
    let passage = DictationLibrary.preview(text, matching: " cafe ")
    #expect(passage.hasPrefix("…"))
    #expect(passage.hasSuffix("the Café meeting."))
    #expect(DictationLibrary.preview(text, matching: " cafe ", startAtMatch: true) == "…Café meeting.")
    #expect(DictationLibrary.preview("with sundae team", matching: "team", startAtMatch: true) == "…team")
    #expect(DictationLibrary.preview(text, matching: "Here", startAtMatch: true) == text)
    #expect(DictationLibrary.preview("One\nTwo", matching: "two") == "…Two")
    #expect(DictationLibrary.preview("A\nB\nCafé", matching: "cafe") == "…Café")
    let smart = "📱 It’s late. I can’t go."
    #expect(DictationLibrary.preview(smart, matching: "CAN'T", startAtMatch: true) == "…can’t go.")
    for query in ["", "  ", "Here", "missing"] {
      #expect(DictationLibrary.preview(text, matching: query) == text)
    }
  }

  @Test("Saving can be retried after a storage failure without losing a dictation")
  func retry() async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let (store, library) = await makeOpenLibrary(in: folder)
    try Data().write(to: folder)
    library.saveNote("Keep this")
    await library.flush()
    #expect(library.saveFailed)
    try FileManager.default.removeItem(at: folder)
    library.save()
    await library.flush()
    #expect(!library.saveFailed)
    #expect(store.load().first?.text == "Keep this")
  }

  private func assertSingleImported(
    _ entry: SavedTranscript, in library: DictationLibrary, inbox: URL, defaults: UserDefaults
  ) async {
    await library.flush()
    #expect(library.entries == [entry])
    #expect(DictationStats.load(from: defaults).dictations == 1)
    #expect(KeyboardResult.pending(in: inbox).isEmpty)
  }

  @Test("A new Library reports no failed save and takes keyboard results only once open, and once each")
  func imports() async {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let library = DictationLibrary(store: TranscriptStore(url: folder.appending(path: "history.json")))
    #expect(!library.saveFailed)
    let inbox = folder.appending(path: "inbox")
    let defaults = freshDefaults()
    let date = Date(timeIntervalSince1970: 1_750_000_000)
    let entry = SavedTranscript(kind: .dictation, date: date, text: "Good morning")
    #expect(KeyboardResult(entry: entry, duration: 1).enqueue(in: inbox))
    await library.importKeyboardResults(from: inbox, defaults: defaults)
    #expect(library.entries.isEmpty)
    #expect(KeyboardResult.pending(in: inbox).count == 1)

    // Two activations at once: the second finds the first at work and leaves it to it.
    await library.open()
    let other = Task { await library.importKeyboardResults(from: inbox, defaults: defaults) }
    await library.importKeyboardResults(from: inbox, defaults: defaults)
    await other.value
    await assertSingleImported(entry, in: library, inbox: inbox, defaults: defaults)
  }

  @Test("An activation during an import leaves its receipt alone, so the retried save still counts the dictation")
  func overlappingImport() async throws {
    let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let inbox = root.appending(path: "inbox")
    let parent = root.appending(path: "library")
    let library = DictationLibrary(store: TranscriptStore(url: parent.appending(path: "history.json")))
    let defaults = freshDefaults()
    let date = Date(timeIntervalSince1970: 1_750_000_000)
    let entry = SavedTranscript(kind: .dictation, date: date, text: "Good morning")
    try #require(KeyboardResult(entry: entry, duration: 1).enqueue(in: inbox))
    await library.open()
    // A file in place of the Library's folder fails the save, so the result
    // stays in the inbox for whichever import reads it, however the two interleave.
    try Data().write(to: parent)
    let other = Task { await library.importKeyboardResults(from: inbox, defaults: defaults) }
    await library.importKeyboardResults(from: inbox, defaults: defaults)
    await other.value
    try #require(library.saveFailed)
    try FileManager.default.removeItem(at: parent)
    library.save()
    await assertSingleImported(entry, in: library, inbox: inbox, defaults: defaults)
  }

  @Test("A note saved before open() finishes is merged with existing history rather than overwritten")
  func coldLaunchSaveRace() async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = TranscriptStore(url: folder.appending(path: "history.json"))
    let existing = SavedTranscript(kind: .dictation, date: Date(timeIntervalSince1970: 1_750_000_000), text: "Old note")
    try store.save([existing])

    let library = DictationLibrary(store: store)
    let opening = Task { await library.open() }
    library.saveNote("Brand new note")
    library.save()
    await opening.value
    await library.flush()

    #expect(library.entries.map(\.text) == ["Brand new note", "Old note"])
    #expect(store.load().map(\.text) == ["Brand new note", "Old note"])
    // Calling open() again is a no-op and never discards in-memory notes.
    await library.open()
    #expect(library.entries.map(\.text) == ["Brand new note", "Old note"])

    // A pre-open delete also waits for open() instead of overwriting history.json with [].
    let second = DictationLibrary(store: store)
    let secondOpen = Task { await second.open() }
    second.delete(existing.id)
    second.save()
    await secondOpen.value
    await second.flush()
    #expect(second.entries.map(\.text) == ["Brand new note"])
    #expect(store.load().map(\.text) == ["Brand new note"])
  }

  @Test("concurrent open() calls while the first load is in flight only load once")
  func concurrentOpenLoadsOnce() async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = TranscriptStore(url: folder.appending(path: "history.json"))
    let existing = SavedTranscript(kind: .dictation, date: Date(timeIntervalSince1970: 1_750_000_000), text: "Old")
    try store.save([existing])

    let (startedStream, started) = AsyncStream.makeStream(of: Void.self)
    let (releaseStream, release) = AsyncStream.makeStream(of: Void.self)
    actor LoadCounter {
      var count = 0

      func increment() -> Int {
        count += 1
        return count
      }
    }
    let counter = LoadCounter()
    let library = DictationLibrary(store: store) { store in
      if await counter.increment() == 1 {
        started.yield()
        var it = releaseStream.makeAsyncIterator()
        _ = await it.next()
      }
      return store.load()
    }

    let first = Task { await library.open() }
    var startedIt = startedStream.makeAsyncIterator()
    _ = await startedIt.next()
    let second = Task { await library.open() }
    await second.value
    release.yield()
    await first.value

    #expect(await counter.count == 1)
    #expect(library.entries.map(\.text) == ["Old"])
  }
}
