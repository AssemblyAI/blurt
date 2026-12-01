import Foundation

/// The frozen samples of what past releases saved (`Tests/SavedData`): one
/// folder per release that changed a saved format, named for that release, and
/// `next/` for a format a change adds before a release names it. The folder's
/// README says why a sample is never edited once a release has shipped it.
enum SavedData {
  /// A `defaults.plist` that isn't a key → value dictionary.
  struct NotADictionary: Error {
    let snapshot: String
  }

  /// The snapshot that holds formats no release has shipped yet. The release bump
  /// (`scripts/release-bump.sh`) renames it for the version it ships in.
  static let next = "next"

  static var root: URL { TestFixtures.url("Tests/SavedData") }

  /// Every snapshot folder on disk, oldest release first and `next` last.
  static var snapshots: [String] {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path(percentEncoded: false))) ?? []
    let releases = names.filter { $0.hasPrefix("v") }.sorted { $0.compare($1, options: .numeric) == .orderedAscending }
    return names.contains(next) ? releases + [next] : releases
  }

  static func url(_ snapshot: String, _ file: String) -> URL {
    root.appending(path: snapshot, directoryHint: .isDirectory).appending(path: file)
  }

  /// The snapshots that hold `file`, oldest first.
  static func snapshots(holding file: String) -> [String] {
    snapshots.filter { FileManager.default.fileExists(atPath: url($0, file).path(percentEncoded: false)) }
  }

  /// `snapshot`'s `defaults.plist`: the defaults domain that release left behind.
  static func values(_ snapshot: String) throws -> [String: Any] {
    let data = try Data(contentsOf: url(snapshot, "defaults.plist"))
    // `format:` is an unsafe pointer (an out-parameter this passes as nil), so
    // strict memory safety wants the call marked.
    let plist = try unsafe PropertyListSerialization.propertyList(from: data, format: nil)
    guard let values = plist as? [String: Any] else {
      throw NotADictionary(snapshot: snapshot)
    }
    return values
  }

  /// A fresh defaults suite holding exactly what `snapshot`'s `defaults.plist` does,
  /// with the types it was written as (an integer keycode, a real origin, a bool).
  static func defaults(_ snapshot: String) throws -> UserDefaults {
    let defaults = freshDefaults("SavedData-\(snapshot)")
    for (key, value) in try values(snapshot) {
      defaults.set(value, forKey: key)
    }
    return defaults
  }

  /// Every line of `snapshot`'s `dictations.jsonl`, as JSON objects.
  static func logLines(_ snapshot: String) throws -> [[String: Any]] {
    let text = try String(contentsOf: url(snapshot, "dictations.jsonl"), encoding: .utf8)
    return try text.split(separator: "\n").map { line in
      guard let object = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else {
        throw NotADictionary(snapshot: snapshot)
      }
      return object
    }
  }

  /// The JSON type of a decoded value, for comparing a frozen line's fields with
  /// what the current writer emits: a renamed key and a retyped one both split
  /// the corpus. The log writes only strings and string arrays, so a number and
  /// a bool share the last bucket.
  static func jsonType(_ value: Any) -> String {
    switch value {
    case is String:
      "string"

    case is [Any]:
      "array"

    case is [String: Any]:
      "object"

    default:
      "scalar"
    }
  }
}
