import BlurtEngine
import Foundation
import Testing

@testable import BlurtiOSCore

@MainActor
struct KeyboardImportRetryTests {
  @Test(
    "Retrying a keyboard import counts it once and respects a later deletion",
    arguments: [false, true], [false, true])
  func retryImport(onActivation: Bool, deleteAfterRetry: Bool) async throws {
    let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let files = FileManager.default
    defer { try? files.removeItem(at: root) }
    let inbox = root.appending(path: "inbox")
    let parent = root.appending(path: "library")
    let history = TranscriptStore(url: parent.appending(path: "history.json"))
    let library = DictationLibrary(store: history)
    let defaults = unsafe SharedStore.scratch().defaults
    let entry = SavedTranscript(kind: .dictation, date: .now, text: "Test words")
    let result = KeyboardResult(entry: entry, duration: 2)
    try #require(result.enqueue(in: inbox))
    await library.open()

    // A file in place of the parent directory forces the first save to fail.
    try Data().write(to: parent)
    await library.importKeyboardResults(from: inbox, defaults: defaults)
    try #require(library.saveFailed)
    #expect(KeyboardResult.pending(in: inbox).count == 1)
    #expect(DictationStats.load(from: defaults).dictations == 0)
    try files.removeItem(at: parent)

    if onActivation {
      await library.importKeyboardResults(from: inbox, defaults: defaults)
    } else {
      // MainView's Try Again button retries the save in this same app session.
      library.save()
      await library.flush()
    }
    try #require(!library.saveFailed)
    try #require(history.load().map(\.id) == [entry.id])
    #expect(KeyboardResult.pending(in: inbox).isEmpty)
    let stats = DictationStats.load(from: defaults)
    #expect(stats.dictations == 1)
    #expect(stats.words == 2)
    #expect(stats.secondsSpoken == 2)
    if deleteAfterRetry {
      library.delete(entry.id)
      await library.flush()
      try #require(history.load().isEmpty)
    }

    // RootView imports again on the next activation.
    await library.importKeyboardResults(from: inbox, defaults: defaults)
    let expected = deleteAfterRetry ? [] : [entry.id]
    #expect(library.entries.map(\.id) == expected)
    #expect(history.load().map(\.id) == expected)
    #expect(KeyboardResult.pending(in: inbox).isEmpty)
    #expect(DictationStats.load(from: defaults).dictations == 1)
  }
}
