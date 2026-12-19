import BlurtEngine
import Foundation
import Testing

@testable import BlurtiOSCore

@MainActor
@Suite("Dictation Library")
struct DictationLibraryTests {
  @Test("Relaunch keeps expanded text, style, order and repeated words beyond the recent ring")
  func relaunch() async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = TranscriptStore(url: folder.appending(path: "history.json"))
    var forgotten: [UUID] = []
    let library = DictationLibrary(store: store) { forgotten.append($0) }
    await library.open()
    var ring = RecentDictations()
    let date = Date(timeIntervalSince1970: 1_750_000_000)
    for offset in 0...RecentDictations.capacity {
      ring.record(
        "Café email@example.com", at: date.addingTimeInterval(Double(offset)), spoken: "my email", style: "Casual"
      )
      library.record(ring)
    }
    let newest = try #require(library.entries.first)
    #expect(library.entries.count == RecentDictations.capacity + 1)
    #expect(library.entries.last?.date == date)
    library.delete(newest.id)
    #expect(forgotten == [newest.id])
    library.record(ring)
    ring.record("Another note", at: date.addingTimeInterval(200))
    library.record(ring)
    await library.flush()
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
    try Data().write(to: folder)
    let store = TranscriptStore(url: folder.appending(path: "history.json"))
    let library = DictationLibrary(store: store)
    var ring = RecentDictations()
    ring.record("Keep this", at: Date())
    library.record(ring)
    await library.flush()
    #expect(library.saveFailed)
    try FileManager.default.removeItem(at: folder)
    library.save()
    await library.flush()
    #expect(!library.saveFailed)
    #expect(store.load().first?.text == "Keep this")
  }
}
