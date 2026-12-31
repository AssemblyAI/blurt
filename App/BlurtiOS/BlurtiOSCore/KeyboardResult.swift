import BlurtEngine
package import Foundation
import os

/// One atomic file per finished dictation avoids a read-modify-write race
/// among keyboards. The app imports these into its private Library on activation.
package nonisolated struct KeyboardResult: Codable, Sendable {
  package static var directory: URL? {
    FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: BlurtShared.appGroup)?
      .appendingPathComponent("KeyboardResults", isDirectory: true)
  }

  let entry: SavedTranscript
  let duration: Double

  static func pending(in directory: URL) -> [(URL, Self)] {
    let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
    return (files ?? []).compactMap { file in
      guard file.pathExtension == "json", let data = try? Data(contentsOf: file),
        let result = try? JSONDecoder().decode(Self.self, from: data)
      else {
        return nil
      }
      return (file, result)
    }
  }

  /// The queued entry with this id, or nil once the app has imported it.
  package static func queued(_ id: UUID, in directory: URL? = Self.directory) -> Self? {
    guard let file = directory.map({ url(for: id, in: $0) }), let data = try? Data(contentsOf: file) else {
      return nil
    }
    return try? JSONDecoder().decode(Self.self, from: data)
  }

  package static func discard(_ id: UUID, in directory: URL? = Self.directory) {
    guard let directory else {
      return
    }
    do {
      try FileManager.default.removeItem(at: url(for: id, in: directory))
    } catch CocoaError.fileNoSuchFile {
      // The app imported it first, or it is still being transcribed.
    } catch {
      HostIdentity.current.logger("Library").error("Could not remove a canceled dictation.")
    }
  }

  private static func url(for id: UUID, in directory: URL) -> URL {
    directory.appendingPathComponent(id.uuidString).appendingPathExtension("json")
  }

  package func enqueue(in directory: URL? = Self.directory) -> Bool {
    guard let directory else {
      return false
    }
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      let file = Self.url(for: entry.id, in: directory)
      // A dictation cut off by the lock is saved while the phone is locked,
      // when a fully protected file can't be created.
      try JSONEncoder().encode(self).write(to: file, options: [.atomic, .completeFileProtectionUnlessOpen])
      return true
    } catch {
      HostIdentity.current.logger("Library").error(
        "Could not queue dictation: \(error.localizedDescription, privacy: .public)"
      )
      return false
    }
  }
}
