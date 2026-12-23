package import BlurtEngine
package import Foundation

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

  package func enqueue(in directory: URL? = Self.directory) -> Bool {
    guard let directory else {
      return false
    }
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      let file = directory.appendingPathComponent(entry.id.uuidString).appendingPathExtension("json")
      try JSONEncoder().encode(self).write(to: file, options: [.atomic, .completeFileProtection])
      return true
    } catch {
      return false
    }
  }
}
