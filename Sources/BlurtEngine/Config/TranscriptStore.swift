public import Foundation
import Synchronization
import os

/// The saved history: one JSON array, newest first, every entry kept. Read
/// once at launch and rewritten whole on each change — text only, so even
/// thousands of entries stay a few megabytes.
public final class TranscriptStore: Sendable {
  /// Never replace the only copy of a history we could not read in full.
  /// Keep the failed operation so a later save retries it before replacing
  /// the file. The lock also serializes the launch read with a quit-time read.
  private enum Recovery: Sendable {
    case move(String)
    case backup

    func preserve(_ url: URL) throws {
      func destination(_ tag: String) -> URL {
        url.deletingPathExtension().appendingPathExtension("\(tag)-\(UUID().uuidString).json")
      }
      switch self {
      case .move(let reason):
        try FileManager.default.moveItem(at: url, to: destination(reason))

      case .backup:
        try FileManager.default.copyItem(at: url, to: destination("backup"))
      }
    }
  }

  /// One entry of the list, or nil if it won't decode.
  private struct Lossy: Decodable {
    let value: SavedTranscript?

    init(from decoder: any Decoder) { value = try? SavedTranscript(from: decoder) }
  }

  /// `~/Library/Application Support/<data directory>/history.json` — `Blurt`,
  /// or `Blurt Dev` for a debug build (`HostIdentity.dataDirectoryName`).
  public static var defaultURL: URL {
    URL.applicationSupportDirectory
      .appending(path: HostIdentity.current.dataDirectoryName, directoryHint: .isDirectory)
      .appending(path: "history.json")
  }

  /// Where the main window's recordings are written, beside the history that
  /// points at them: `…/<data directory>/Recordings`.
  public static var recordingsDirectory: URL {
    defaultURL.deletingLastPathComponent().appending(path: "Recordings", directoryHint: .isDirectory)
  }

  /// Where read-aloud clips are kept: `…/<data directory>/Read Aloud`.
  public static var readAloudDirectory: URL {
    defaultURL.deletingLastPathComponent().appending(path: "Read Aloud", directoryHint: .isDirectory)
  }

  private static let log = HostIdentity.current.logger("TranscriptStore")
  private let url: URL
  private let recovery = Mutex<Recovery?>(nil)

  public init(url: URL = TranscriptStore.defaultURL) {
    self.url = url
  }

  /// "Recording 2026-10-30 at 10.04.08.123.m4a" — a recording's file, named
  /// the way macOS names a screenshot, so recordings sort by time and read like
  /// the system's own.
  public static func recordingFileName(at date: Date) -> String {
    "Recording \(fileStamp(date)).m4a"
  }

  /// "Read 2026-10-30 at 10.04.08.123.wav" — a read-aloud clip's file, beside
  /// the recordings and named the same way.
  static func readAloudClipFileName(at date: Date) -> String {
    "Read \(fileStamp(date)).wav"
  }

  /// "2026-10-30 at 10.04.08.123" — how recordings and read-aloud clips are
  /// named: sortable, readable like the system's screenshots, and to the
  /// millisecond, so two in one second never share a file.
  public static func fileStamp(_ date: Date) -> String {
    date.formatted(
      Date.VerbatimFormatStyle(
        format:
          "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) at \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits).\(secondFraction: .fractional(3))",
        timeZone: .current,
        calendar: Calendar(identifier: .gregorian)
      )
    )
  }

  /// `current` with the `saved` entries it doesn't already have appended: the
  /// history only grows, and an entry made this session wins over a saved
  /// copy with its id. The one rule for both merges — launch reading the saved
  /// history in under what is already on screen (`TranscriptWriter.open`), and
  /// a quit before that read finished (`TranscriptWriter.saveNow`).
  public static func merging(_ current: [SavedTranscript], saved: [SavedTranscript]) -> [SavedTranscript] {
    let present = Set(current.map(\.id))
    return current + saved.filter { !present.contains($0.id) }
  }

  /// Every saved transcript, newest first; empty when there is no file yet.
  ///
  /// Decoded an entry at a time, so one that won't decode — a kind a newer
  /// build wrote, read by an older one — costs that entry, not the history.
  /// When any are skipped the file is copied aside first
  /// (`history.backup-<id>.json`), since the next save drops them — once:
  /// until a save replaces the file, every later load would skip the same
  /// entries, and a backup with the same contents is already there. A file
  /// that isn't a list at all is moved aside (`history.corrupt-<id>.json`)
  /// rather than left for the next save to overwrite — and so is one that is
  /// there but can't be read (`history.unreadable-<id>.json`: its
  /// permissions, an I/O error). Only a missing file is an empty history; any
  /// other failed read answered empty would have the next save replace every
  /// entry the user has.
  public func load() -> [SavedTranscript] {
    recovery.withLock { pending in
      let entries = read(recovery: &pending)
      do {
        try pending?.preserve(url)
        pending = nil
      } catch {
        Self.log.error("Could not protect the previous Library. Writes blocked until recovery succeeds.")
      }
      return entries
    }
  }

  private func read(recovery: inout Recovery?) -> [SavedTranscript] {
    recovery = nil
    let data: Data
    do {
      data = try Data(contentsOf: url)
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
      return []
    } catch {
      recovery = .move("unreadable")
      return []
    }
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    guard let entries = try? decoder.decode([Lossy].self, from: data) else {
      recovery = .move("corrupt")
      return []
    }
    let kept = entries.compactMap(\.value)
    if kept.count < entries.count, !hasBackup(of: data) {
      recovery = .backup
    }
    return kept
  }

  /// Whether a `backup-` copy of this history already holds exactly `data`.
  /// Read only on a load that skipped entries, so the scan is off the usual path.
  private func hasBackup(of data: Data) -> Bool {
    let directory = url.deletingLastPathComponent()
    let prefix = url.deletingPathExtension().lastPathComponent + ".backup-"
    let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
    return urls.contains { url in
      url.lastPathComponent.hasPrefix(prefix) && (try? Data(contentsOf: url)) == data
    }
  }

  /// Replaces the saved list with `entries`, newest first.
  public func save(_ entries: [SavedTranscript]) throws {
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true
    )
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    let data = try encoder.encode(entries)
    try recovery.withLock { pending in
      try pending?.preserve(url)
      pending = nil
      try data.write(to: url, options: .atomic)
    }
  }
}
