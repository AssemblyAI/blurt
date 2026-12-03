import Foundation
import Testing

@testable import BlurtEngine

/// The history and the dictation log exactly as past releases wrote them
/// (`Tests/SavedData/<release>/history.json`, `dictations.jsonl`), read through
/// today's code. `TranscriptStore` decodes an entry at a time and skips one it
/// can't read, so a field made required, a key renamed or a kind respelled
/// doesn't fail anything at launch: it quietly costs the user those entries.
/// These are what notice.
@Suite("Saved history and logs from past releases")
struct SavedHistoryFixtureTests {
  /// `snapshot`'s history loaded by `TranscriptStore` from a copy in `directory`,
  /// with whatever the load set aside beside it (a backup of skipped entries, a
  /// corrupt file moved out of the way).
  static func load(_ snapshot: String, in directory: URL) throws -> (entries: [SavedTranscript], setAside: [String]) {
    let copy = directory.appending(path: "history.json")
    try FileManager.default.copyItem(at: SavedData.url(snapshot, "history.json"), to: copy)
    let entries = TranscriptStore(url: copy).load()
    let names = try FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false))
    return (entries, names.filter { $0 != "history.json" })
  }

  /// `snapshot`'s history as raw JSON objects, as the release wrote them.
  static func rawHistory(_ snapshot: String) throws -> [[String: Any]] {
    let data = try Data(contentsOf: SavedData.url(snapshot, "history.json"))
    let object = try JSONSerialization.jsonObject(with: data)
    return try #require(object as? [[String: Any]])
  }

  /// Every key the dictation log writes today, with its JSON type, read off an
  /// entry with every field set.
  static func currentLogFields() throws -> [String: String] {
    let context = TranscriptionContext(
      appName: "App",
      priorText: "Prior",
      windowTitle: "Window",
      fieldLabel: "Field",
      selectedText: "Selected",
      keyTerms: ["Term"]
    )
    let entry = DictationLog.makeEntry(
      transcript: "Text",
      context: context,
      now: Date(),
      contextPrompt: "Prompt",
      rewriteMode: .fast,
      outcome: .pasted
    )
    let line = try DictationLog.makeEncoder().encode(entry)
    let object = try JSONSerialization.jsonObject(with: line)
    let fields = try #require(object as? [String: Any])
    return fields.mapValues(SavedData.jsonType)
  }

  @Test("every snapshot's history loads whole: nothing skipped, nothing set aside")
  func everyHistoryLoadsWhole() throws {
    let snapshots = SavedData.snapshots(holding: "history.json")
    #expect(!snapshots.isEmpty)
    for snapshot in snapshots {
      let written = try Self.rawHistory(snapshot).count
      try withTemporaryDirectory(named: "SavedHistory") { directory in
        let loaded = try Self.load(snapshot, in: directory)
        #expect(loaded.entries.count == written, "\(snapshot): an entry the release wrote no longer decodes")
        #expect(loaded.setAside.isEmpty, "\(snapshot): the load set \(loaded.setAside) aside")
      }
    }
  }

  @Test("v0.1.73's history reads back field by field")
  func v0173History() throws {
    let entries = try withTemporaryDirectory(named: "SavedHistory") { try Self.load("v0.1.73", in: $0).entries }
    #expect(entries.map(\.kind) == [.dictation, .readAloud, .recording, .file, .dictation])
    let styled = try #require(entries.first)
    #expect(styled.text == "Ship the release notes after lunch.")
    #expect(styled.style == "8E2A4C6D-1B3F-4A5E-9C7D-0F1E2D3C4B5A")
    let dictated = try Date("2026-11-30T17:42:09Z", strategy: .iso8601)
    #expect(styled.date == dictated)
    #expect(!styled.hasAudio)
    let clip = entries[1]
    #expect(clip.request == "What does this say?")
    #expect(clip.fileURL?.lastPathComponent == "Read 2026-11-29 at 09.05.31.204.wav")
    #expect(clip.ownsAudio)
    let recording = entries[2]
    #expect(recording.title == "Weekly planning")
    #expect(recording.plainText == "Lorem ipsum. Dolor sit amet.")
    #expect(recording.results == ["summary": "Lorem ipsum.", "custom": "Dolor."])
    #expect(recording.customRequest == "Translate to French")
    let file = entries[3]
    #expect(file.fileBookmark == Data("not a real bookmark".utf8))
    #expect(file.needsTranscription)
    // A bookmark that no longer resolves falls back to the saved path.
    #expect(file.audioURL == file.fileURL)
    let plain = entries[4]
    #expect(plain.text == "Hello world")
    #expect(plain.style == nil)
    #expect(plain.results.isEmpty)
  }

  @Test("a history read from a past release saves and reads back unchanged")
  func historyRoundTrips() throws {
    for snapshot in SavedData.snapshots(holding: "history.json") {
      try withTemporaryDirectory(named: "SavedHistory") { directory in
        let entries = try Self.load(snapshot, in: directory).entries
        let resaved = TranscriptStore(url: directory.appending(path: "resaved.json"))
        try resaved.save(entries)
        #expect(resaved.load() == entries, "\(snapshot)")
      }
    }
  }

  @Test("every history field and kind saved today has a sample in some snapshot")
  func everyHistoryFieldHasASnapshot() throws {
    var keys = Set<String>()
    var kinds = Set<String>()
    for snapshot in SavedData.snapshots(holding: "history.json") {
      for entry in try Self.rawHistory(snapshot) {
        keys.formUnion(entry.keys)
        if let kind = entry["kind"] as? String { kinds.insert(kind) }
      }
    }
    // Every stored property, nil or not: synthesized `Codable` writes each set one
    // under its own name, so a field no sample sets is one no sample can catch.
    let blank = Mirror(reflecting: SavedTranscript(kind: .dictation, date: Date(), text: ""))
    let fields = blank.children.compactMap(\.label)
    let missingFields = fields.filter { !keys.contains($0) }
    #expect(
      missingFields.isEmpty, "no snapshot's history.json sets \(missingFields) — add an entry to Tests/SavedData/next")
    let missingKinds = SavedTranscript.Kind.allCases.map(\.rawValue).filter { !kinds.contains($0) }
    #expect(missingKinds.isEmpty, "no snapshot's history.json has a \(missingKinds) — add one to Tests/SavedData/next")
  }

  @Test("every key a past dictation log holds is still written, as the same JSON type")
  func logKeysSurvive() throws {
    let current = try Self.currentLogFields()
    for snapshot in SavedData.snapshots(holding: "dictations.jsonl") {
      for line in try SavedData.logLines(snapshot) {
        for (key, value) in line {
          #expect(
            current[key] == SavedData.jsonType(value),
            "\(snapshot) wrote \(key) as \(SavedData.jsonType(value)); today it is \(current[key] ?? "not written")"
          )
        }
      }
    }
  }

  @Test("every key the dictation log writes today has a sample in some snapshot")
  func everyLogKeyHasASnapshot() throws {
    var frozen = Set<String>()
    for snapshot in SavedData.snapshots(holding: "dictations.jsonl") {
      for line in try SavedData.logLines(snapshot) { frozen.formUnion(line.keys) }
    }
    let missing = try Self.currentLogFields().keys.filter { !frozen.contains($0) }.sorted()
    #expect(missing.isEmpty, "no snapshot's dictations.jsonl has \(missing) — add a line to Tests/SavedData/next")
  }
}
