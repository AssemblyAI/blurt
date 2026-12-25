import Foundation
import Testing

@testable import AssemblyAI
@testable import BlurtEngine

/// Each test that genuinely needs a file gets a fresh empty one in a unique temp
/// directory, removed when `body` returns, so the host's real
/// `~/Library/Logs/Blurt/dictations.jsonl` is never touched. Internal so the
/// gate suites (`DictationLogGateTests`, `DictationLogRemovalTests`) share it,
/// along with `readLog`.
func withTempLogURL(_ body: (URL) throws -> Void) throws {
  try withTempLogFile("dictations.jsonl", body)
}

func readLog(_ url: URL) -> String {
  (try? String(contentsOf: url, encoding: .utf8)) ?? ""
}

/// The first written line decoded back as `type`, so a test can require the entry
/// actually landed before asserting anything about what the line does *not*
/// contain. Internal so `DictationErrorLogTests` reads its own log the same way.
func firstEntry<Entry: Decodable>(in url: URL, as type: Entry.Type) -> Entry? {
  guard let line = readLog(url).split(separator: "\n").first.map(String.init) else {
    return nil
  }
  return try? JSONDecoder().decode(type, from: Data(line.utf8))
}

/// The on-disk format itself: what only a real file can answer — lazy creation,
/// one-object-per-line framing, append order, and that a nil field is omitted
/// rather than serialized as `null`.
@Suite("DictationLog.write")
struct DictationLogTests {
  @Test("creates the file on first append")
  func createsFileOnFirstAppend() throws {
    try withTempLogURL { url in
      #expect(!FileManager.default.fileExists(atPath: url.path))
      DictationLog.write(transcript: "Hi.", to: url, now: Date())
      #expect(FileManager.default.fileExists(atPath: url.path))
    }
  }

  @Test("writes one JSON object per line, terminated by \\n")
  func writesOneJSONLine() throws {
    try withTempLogURL { url in
      DictationLog.write(
        transcript: "Polished.", to: url, now: Date(timeIntervalSince1970: 1_700_000_000)
      )
      let contents = readLog(url)
      #expect(contents.hasSuffix("\n"))
      // One data line + one trailing empty (from the \n).
      #expect(contents.split(separator: "\n", omittingEmptySubsequences: false).count == 2)
      let decoded = try #require(firstEntry(in: url, as: DecodedEntry.self))
      #expect(decoded.transcript == "Polished.")
      #expect(decoded.ts.contains("2023-11-14"))
    }
  }

  @Test("appends in order, preserves existing entries")
  func appendsInOrder() throws {
    try withTempLogURL { url in
      let t0 = Date(timeIntervalSince1970: 1_700_000_000)
      DictationLog.write(transcript: "A.", to: url, now: t0)
      DictationLog.write(transcript: "B.", to: url, now: t0.addingTimeInterval(1))
      DictationLog.write(transcript: "C.", to: url, now: t0.addingTimeInterval(2))
      let decoded = readLog(url)
        .split(separator: "\n", omittingEmptySubsequences: true)
        .compactMap { try? JSONDecoder().decode(DecodedEntry.self, from: Data($0.utf8)) }
      #expect(decoded.map(\.transcript) == ["A.", "B.", "C."])
    }
  }

  @Test("a nil entry field is omitted from the line, not written as null")
  func nilFieldsAreOmitted() throws {
    try withTempLogURL { url in
      DictationLog.write(transcript: "p", to: url, now: Date(), context: nil)
      // Non-vacuous: the line has to exist and carry the transcript before its
      // *missing* keys mean anything.
      let entry = try #require(firstEntry(in: url, as: DecodedEntry.self))
      #expect(entry.transcript == "p")
      // `Entry.encode(to:)` uses `encodeIfPresent`, so a nil field is absent rather
      // than `"selected":null` — and it skips an empty `keyterms` for the same
      // reason, since a plain array would otherwise encode as `[]` on every line.
      let line = readLog(url)
      #expect(!line.contains("selected"))
      #expect(!line.contains("stt_prompt"))
      #expect(!line.contains("keyterms"))
      #expect(!line.contains("rewrite_mode"))
    }
  }

  @Test("a non-empty prompt/keyterms pair is written, with its values intact")
  func conditionalFieldsAreWrittenWhenPresent() throws {
    // The other direction of the same contract. `nilFieldsAreOmitted` pins the
    // conditional arms' *skip*; without this, `encode(to:)` could stop writing
    // either field entirely and only the negative test would still pass — leaving
    // the corpus with no record of what steering a request carried.
    try withTempLogURL { url in
      let context = TranscriptionContext(
        appName: "Mail", priorText: "Hi Sam,", keyTerms: ["AssemblyAI", "LeMUR"]
      )
      DictationLog.write(
        transcript: "p", to: url, now: Date(), context: context, contextPrompt: "Hi Sam,", rewriteMode: .smart
      )

      let entry = try #require(firstEntry(in: url, as: DecodedEntry.self))
      #expect(entry.keyterms == ["AssemblyAI", "LeMUR"])
      #expect(entry.sttPrompt == "Hi Sam,")
      #expect(readLog(url).contains(#""rewrite_mode":"smart""#))
    }
  }

  @Test("creates new log files with owner-only permissions (0600)")
  func createsFileWithOwnerOnlyPermissions() throws {
    try withTempLogURL { url in
      DictationLog.write(transcript: "Secret.", to: url, now: Date())
      let attributes = try FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))
      let mode = try #require(attributes[.posixPermissions] as? Int)
      #expect(mode & 0o777 == 0o600)
    }
  }

  @Test("refuses to write through a symlink")
  func refusesToWriteThroughSymlink() throws {
    try withTempLogURL { target in
      try "keep".write(to: target, atomically: true, encoding: .utf8)
      try withTempLogURL { link in
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        DictationLog.write(transcript: "Should not append.", to: link, now: Date())
        #expect(readLog(target) == "keep")
      }
    }
  }
}
