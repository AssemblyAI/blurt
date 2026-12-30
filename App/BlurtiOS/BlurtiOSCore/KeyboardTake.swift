import BlurtEngine
import Foundation

/// What the model knows about the recording in progress. Each recording has
/// a queue entry of its own, so parts of a resumed dictation that finish out of
/// order never overwrite one another. The checkmark joins them.
nonisolated struct KeyboardTake {
  let id = UUID()
  let style: String?
  let isDraft: Bool
  /// Recordings of the same dictation that a lock cut off, oldest first.
  let earlierParts: [UUID]
  /// Spoken before this recording, in seconds.
  let earlierDuration: Double

  var isResumed: Bool { !earlierParts.isEmpty }

  static func joined(_ texts: [String]) -> String {
    texts.reduce(into: "") { text, next in
      text += InsertionSeparator.withLeadingSeparator(next, after: text)
    }
  }

  func result(
    _ prepared: PreparedDictation, seconds: Double, after earlier: [KeyboardResult] = [], date: Date = Date()
  ) -> KeyboardResult {
    let text = Self.joined(earlier.map(\.entry.text) + [prepared.text])
    let entry = SavedTranscript(kind: .dictation, date: date, text: text, id: id, style: style)
    return KeyboardResult(entry: entry, duration: earlier.reduce(seconds) { $0 + $1.duration })
  }
}
